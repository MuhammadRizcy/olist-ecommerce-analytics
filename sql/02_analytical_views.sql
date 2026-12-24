-- 1. vw_order_master

CREATE OR REPLACE VIEW public.vw_order_master AS
WITH item_agg AS (
    SELECT
        order_id,
        COUNT(*)                    AS total_items,
        SUM(price)                  AS gmv_produk,
        SUM(freight_value)          AS total_ongkir,
        SUM(price + freight_value)  AS total_tagihan
    FROM public.order_items
    GROUP BY order_id
),
pay_agg AS (
    SELECT
        order_id,
        SUM(payment_value)      AS total_bayar,
        MAX(payment_installments) AS max_cicilan,
        STRING_AGG(
            DISTINCT COALESCE(payment_type, 'unknown')::text,
            ', '
            ORDER BY COALESCE(payment_type, 'unknown')::text
        )                       AS metode_bayar
    FROM public.order_payments
    GROUP BY order_id
),
review_dedup AS (

    SELECT
        ranked.order_id,
        ranked.review_score,
        ranked.review_creation_date
    FROM (
        SELECT
            order_id,
            review_score,
            review_creation_date,
            ROW_NUMBER() OVER (
                PARTITION BY order_id
                ORDER BY
                    review_answer_timestamp DESC NULLS LAST,
                    review_creation_date    DESC NULLS LAST,
                    review_id               DESC
            ) AS rn
        FROM public.order_reviews
    ) ranked
    WHERE ranked.rn = 1
)
SELECT
    o.order_id,
    o.customer_id,
    c.customer_unique_id,
    c.customer_city,
    c.customer_state,
    o.order_purchase_timestamp,
    o.order_purchase_timestamp::date                            AS purchase_date,
    DATE_TRUNC('month', o.order_purchase_timestamp)::date       AS purchase_month,
    (
        o.order_purchase_timestamp >= TIMESTAMP '2017-01-01 00:00:00'
        AND o.order_purchase_timestamp < TIMESTAMP '2018-09-01 00:00:00'
    )                                                           AS is_full_period,
    o.order_approved_at,
    o.order_delivered_carrier_date,
    o.order_delivered_customer_date,
    o.order_estimated_delivery_date,
    COALESCE(i.total_items, 0)                                  AS total_items,
    ROUND(COALESCE(i.gmv_produk, 0), 2)                         AS gmv_produk,
    ROUND(COALESCE(i.total_ongkir, 0), 2)                       AS total_ongkir,
    ROUND(COALESCE(i.total_tagihan, 0), 2)                      AS total_tagihan,
    ROUND(COALESCE(p.total_bayar, 0), 2)                        AS total_bayar,
    p.max_cicilan,
    p.metode_bayar,
    r.review_score,
    r.review_creation_date,
    (o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date) AS selisih_hari_sla,
    (o.order_delivered_customer_date::date > o.order_estimated_delivery_date::date) AS is_late,
    CASE
        WHEN o.order_delivered_customer_date::date > o.order_estimated_delivery_date::date
            THEN 'Terlambat'
        ELSE 'Tepat Waktu'
    END                                                         AS status_sla,
    CASE
        WHEN (o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date) <= 0
            THEN '0. Tepat Waktu / Lebih Awal'
        WHEN (o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date) BETWEEN 1 AND 3
            THEN '1. Telat 1-3 Hari'
        WHEN (o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date) BETWEEN 4 AND 7
            THEN '2. Telat 4-7 Hari'
        WHEN (o.order_delivered_customer_date::date - o.order_estimated_delivery_date::date) BETWEEN 8 AND 14
            THEN '3. Telat 8-14 Hari'
        ELSE '4. Telat > 14 Hari'
    END                                                         AS bucket_keterlambatan,
    ROUND(
        EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_purchase_timestamp)) / 86400.0,
        2
    )                                                           AS durasi_kirim_hari,

    CASE
        WHEN o.order_approved_at IS NOT NULL
         AND o.order_delivered_carrier_date IS NOT NULL
         AND o.order_delivered_carrier_date >= o.order_approved_at
            THEN ROUND(
                EXTRACT(EPOCH FROM (o.order_delivered_carrier_date - o.order_approved_at)) / 86400.0,
                2
            )
        ELSE NULL
    END                                                         AS durasi_seller_hari,
    CASE
        WHEN o.order_delivered_carrier_date IS NOT NULL
         AND o.order_delivered_customer_date >= o.order_delivered_carrier_date
            THEN ROUND(
                EXTRACT(EPOCH FROM (o.order_delivered_customer_date - o.order_delivered_carrier_date)) / 86400.0,
                2
            )
        ELSE NULL
    END                                                         AS durasi_kurir_hari
FROM public.orders o
JOIN public.customers c
    ON o.customer_id = c.customer_id
LEFT JOIN item_agg i
    ON o.order_id = i.order_id
LEFT JOIN pay_agg p
    ON o.order_id = p.order_id
LEFT JOIN review_dedup r
    ON o.order_id = r.order_id
WHERE o.order_status = 'delivered'
  AND o.order_delivered_customer_date IS NOT NULL;



-- 2. vw_sla_impact
CREATE OR REPLACE VIEW public.vw_sla_impact AS
WITH order_with_next AS (
    SELECT
        order_id,
        customer_unique_id,
        is_full_period,
        bucket_keterlambatan,
        review_score,
        durasi_kirim_hari,
        (
            LEAD(order_id) OVER (
                PARTITION BY customer_unique_id
                ORDER BY order_purchase_timestamp, order_id
            ) IS NOT NULL
        ) AS ada_order_berikutnya
    FROM public.vw_order_master
)
SELECT
    bucket_keterlambatan,
    COUNT(*)                                                                AS total_order,
    ROUND(COUNT(*)::numeric * 100.0 / SUM(COUNT(*)) OVER (), 2)             AS porsi_order_pct,
    COUNT(review_score)                                                     AS order_ber_review,
    ROUND(AVG(review_score), 2)                                             AS avg_review_score,
    ROUND(
        COUNT(*) FILTER (WHERE review_score <= 2)::numeric * 100.0
        / NULLIF(COUNT(review_score), 0)::numeric,
        2
    )                                                                       AS persen_bintang_1_2,
    ROUND(
        COUNT(*) FILTER (WHERE review_score = 5)::numeric * 100.0
        / NULLIF(COUNT(review_score), 0)::numeric,
        2
    )                                                                       AS persen_bintang_5,
    ROUND(AVG(durasi_kirim_hari), 2)                                        AS avg_durasi_kirim_hari,
    COUNT(*) FILTER (WHERE ada_order_berikutnya)                            AS repeat_setelahnya,
    ROUND(
        COUNT(*) FILTER (WHERE ada_order_berikutnya)::numeric * 100.0
        / NULLIF(COUNT(*), 0)::numeric,
        2
    )                                                                       AS repeat_rate_pct
FROM order_with_next
WHERE is_full_period = TRUE
GROUP BY bucket_keterlambatan
ORDER BY bucket_keterlambatan;


-- 3. vw_cohort_retention

CREATE OR REPLACE VIEW public.vw_cohort_retention AS
WITH order_bulanan AS (
    SELECT DISTINCT
        customer_unique_id,
        purchase_month
    FROM public.vw_order_master
    WHERE is_full_period = TRUE
),
cohort_awal AS (
    SELECT
        customer_unique_id,
        MIN(purchase_month) AS cohort_month
    FROM order_bulanan
    GROUP BY customer_unique_id
),
aktivitas_cohort AS (
    SELECT
        o.customer_unique_id,
        c.cohort_month,
        o.purchase_month,
        (
            (EXTRACT(YEAR  FROM o.purchase_month) - EXTRACT(YEAR  FROM c.cohort_month)) * 12
          + (EXTRACT(MONTH FROM o.purchase_month) - EXTRACT(MONTH FROM c.cohort_month))
        )::integer AS month_index
    FROM order_bulanan o
    JOIN cohort_awal c
        ON o.customer_unique_id = c.customer_unique_id
),
ukuran_cohort AS (
    SELECT
        cohort_month,
        COUNT(DISTINCT customer_unique_id) AS cohort_size
    FROM aktivitas_cohort
    WHERE month_index = 0
    GROUP BY cohort_month
)
SELECT
    a.cohort_month,
    a.month_index,
    u.cohort_size,
    COUNT(DISTINCT a.customer_unique_id) AS active_customers,
    ROUND(
        COUNT(DISTINCT a.customer_unique_id)::numeric * 100.0
        / NULLIF(u.cohort_size, 0)::numeric,
        2
    )                                    AS retention_rate_pct
FROM aktivitas_cohort a
JOIN ukuran_cohort u
    ON a.cohort_month = u.cohort_month
GROUP BY a.cohort_month, a.month_index, u.cohort_size
ORDER BY a.cohort_month, a.month_index;



--4. vw_category_performance


CREATE OR REPLACE VIEW public.vw_category_performance AS
SELECT
    COALESCE(ct.product_category_name_english, p.product_category_name, 'unknown') AS kategori,
    COUNT(*)                                                                       AS total_item_terjual,
    COUNT(DISTINCT om.order_id)                                                    AS total_order_unik,
    ROUND(SUM(oi.price), 2)                                                        AS gmv_produk,
    ROUND(SUM(oi.freight_value), 2)                                                AS total_ongkir,
    ROUND(AVG(oi.price), 2)                                                        AS avg_harga_item,
    ROUND(
        COUNT(DISTINCT om.order_id) FILTER (WHERE om.is_late = TRUE)::numeric * 100.0
        / NULLIF(COUNT(DISTINCT om.order_id), 0)::numeric,
        2
    )                                                                              AS late_rate_pct,
    ROUND(AVG(om.review_score), 2)                                                 AS avg_review_score,
    ROUND(AVG(om.selisih_hari_sla), 2)                                             AS avg_selisih_hari_sla
FROM public.order_items oi
JOIN public.vw_order_master om
    ON oi.order_id = om.order_id
LEFT JOIN public.products p
    ON oi.product_id = p.product_id
LEFT JOIN public.category_translation ct
    ON p.product_category_name = ct.product_category_name
WHERE om.is_full_period = TRUE
GROUP BY COALESCE(ct.product_category_name_english, p.product_category_name, 'unknown')
ORDER BY ROUND(SUM(oi.price), 2) DESC;


-- 5. vw_state_sla_performance


CREATE OR REPLACE VIEW public.vw_state_sla_performance AS
SELECT
    customer_state,
    COUNT(*)                               AS total_order,
    COUNT(DISTINCT customer_unique_id)     AS total_pembeli_unik,
    ROUND(SUM(gmv_produk), 2)              AS gmv_produk,
    ROUND(SUM(total_ongkir), 2)            AS total_ongkir,
    ROUND(
        COUNT(*) FILTER (WHERE is_late = TRUE)::numeric * 100.0
        / NULLIF(COUNT(*), 0)::numeric,
        2
    )                                      AS late_rate_pct,
    ROUND(AVG(durasi_kirim_hari), 2)       AS avg_durasi_kirim_hari,
    ROUND(AVG(selisih_hari_sla), 2)        AS avg_selisih_hari_sla,
    ROUND(AVG(review_score), 2)            AS avg_review_score
FROM public.vw_order_master
WHERE is_full_period = TRUE
GROUP BY customer_state
ORDER BY COUNT(*) DESC;