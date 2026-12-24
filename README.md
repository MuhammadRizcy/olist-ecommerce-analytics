# Olist E-Commerce Analytics (PostgreSQL & Power BI)

![PostgreSQL](https://img.shields.io/badge/PostgreSQL-18-336791?logo=postgresql&logoColor=white)
![Power BI](https://img.shields.io/badge/Power%20BI-Desktop-F2C811?logo=powerbi&logoColor=black)
![Dataset](https://img.shields.io/badge/Dataset-Olist%20Kaggle-20BEFF?logo=kaggle&logoColor=white)
![License](https://img.shields.io/badge/Data%20License-CC%20BY--NC--SA%204.0-lightgrey)

End-to-end Olist e-commerce analytics with PostgreSQL views and a 2-page Power BI dashboard. This project transforms raw marketplace transaction data into a clean semantic layer and executive-ready reporting focused on delivery SLA performance, customer satisfaction, retention cohorts, and regional/category bottlenecks.

---

## Business Questions

1. **Delivery SLA & Satisfaction:** How severely do delivery delays affect customer review scores (including 1–2 star share) and subsequent repeat-purchase behavior?
2. **Customer Retention:** How many buyers return after their first order when tracked by true unique customer identity (`customer_unique_id`) rather than per-order IDs?
3. **Operational Bottlenecks:** Which product categories and Brazilian states contribute the highest GMV while exhibiting the highest late-delivery rates or SLA variance?

---

## Dashboard Preview

### Page 1 — Overview & SLA Impact
Executive view covering delivered-order volume, GMV, overall delivery SLA health, and review/repeat-order impact broken down across 5 delay severity buckets (`On Time / Early`, `1–3 Days Late`, `4–7 Days Late`, `8–14 Days Late`, and `>14 Days Late`).

![Page 1: Overview & SLA Impact](screenshots/Overview%20&%20SLA%20Impact.png)

### Page 2 — Retention, Category & State SLA
Diagnostic view featuring a monthly cohort retention heatmap, product category GMV vs. late-delivery performance, and state-level SLA benchmarking across Brazil.

![Page 2: Retention & State SLA](screenshots/Retention%20&%20State%20SLA.png)

---

## Analytical Scope & Architecture

* **Reporting Period:** January 2017 – August 2018 (`is_full_period = TRUE`, 20 full calendar months)
* **Order Scope:** `96,203` delivered orders with non-null `order_delivered_customer_date`
* **Database Layer:** 8 relational tables loaded into PostgreSQL 18 + 5 reusable analytical views serving Power BI (`Import` mode)

| View Name | Grain | Purpose |
| :--- | :--- | :--- |
| `vw_order_master` | 1 row per delivered order | Base layer joining `orders`, `customers`, pre-aggregated items/payments, and deduplicated reviews, plus fulfillment lead times and SLA delay buckets |
| `vw_sla_impact` | 1 row per delay bucket | Evaluates review scores, 1–2 star vs. 5-star share, average delivery duration, and next-order repeat rate across SLA buckets |
| `vw_cohort_retention` | 1 row per `(cohort_month, month_index)` | Tracks monthly customer retention percentage from acquisition month (`M0`) onward using `customer_unique_id` |
| `vw_category_performance` | 1 row per product category | Summarizes sold items, unique orders, GMV, freight, average item price, late rate, average review score, and average SLA variance |
| `vw_state_sla_performance` | 1 row per `customer_state` | Benchmarks order volume, unique buyers, GMV, freight, late rate, delivery duration, SLA variance, and review score by state |

---

## Data Quality & Engineering Decisions

Data-cleaning and integrity guards are embedded directly inside `sql/02_analytical_views.sql` so the Power BI model reads analysis-ready data without manual spreadsheet edits:

* **8 of 9 Olist CSVs loaded:** `olist_geolocation_dataset.csv` is intentionally excluded because all geographic analysis runs at the city/state level without lat/lng coordinates.
* **True customer identity:** Cohort retention and repeat-order tracking use `customer_unique_id` instead of `customer_id` (Olist generates a new `customer_id` for every order).
* **Review deduplication:** `order_reviews` is deduplicated per `order_id` using `ROW_NUMBER()` (ordered by latest `review_answer_timestamp`, `review_creation_date`, and `review_id`) to prevent row inflation.
* **Fan-out prevention:** `order_items` (`item_agg`) and `order_payments` (`pay_agg`) are pre-aggregated to `order_id` level before joining to `orders`.
* **Inverted timestamp guard:** `durasi_seller_hari` and `durasi_kurir_hari` return `NULL` when carrier or delivery timestamps precede upstream milestones instead of producing negative durations.
* **Cross-window repeat detection:** In `vw_sla_impact`, the `LEAD()` window function runs across the full delivered history *before* filtering `is_full_period = TRUE`, ensuring follow-up orders placed after August 2018 are still captured.
* **Untranslated category fallback:** `vw_category_performance` resolves category names via `COALESCE(product_category_name_english, product_category_name, 'unknown')`.
* **Metric contract notes:**
  * Original Indonesian column aliases are preserved inside the SQL views as the direct contract consumed by the `.pbix` semantic model.
  * Percentage columns (`*_pct`) are stored on a `0–100` scale in PostgreSQL and divided by `100` in Power BI DAX before percentage formatting.
  * In `vw_category_performance`, `late_rate_pct` is calculated on `DISTINCT order_id`, while `avg_review_score` and `avg_selisih_hari_sla` are averaged at the `order_items` row level (item-weighted).
  * `products` intentionally retains the original Olist CSV header spelling (`product_name_lenght`, `product_description_lenght`) for seamless `\copy` ingestion.

---

## Repository Structure

```text
olist-ecommerce-analytics/
├── .gitignore
├── README.md
├── dashboard/
│   └── olist_ecommerce_dashboard.pbix
├── screenshots/
│   ├── Overview & SLA Impact.png
│   └── Retention & State SLA.png
└── sql/
    ├── 01_schema_and_load.sql
    └── 02_analytical_views.sql
```

*(Raw CSV files are excluded via `.gitignore` to keep the repository lightweight and comply with redistribution best practices.)*

---

## How to Reproduce

1. **Download the raw dataset** from Kaggle ([Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)) and place the 8 CSV files (all except `olist_geolocation_dataset.csv`) into a local `./data/` directory.
2. **Create tables and load CSVs** in PostgreSQL (tested on PostgreSQL 18):
   ```sql
   -- 1) Run the CREATE TABLE statements in sql/01_schema_and_load.sql
   -- 2) Execute the commented \copy commands via psql / pgAdmin PSQL Tool
   ```
3. **Create the analytical views** by running `sql/02_analytical_views.sql` (executes `vw_order_master` first, followed by the 4 downstream views).
4. **Open the dashboard:** Launch `dashboard/olist_ecommerce_dashboard.pbix` in Power BI Desktop. The file uses **Import mode**, so you can explore all visuals immediately without a live database connection; update the PostgreSQL data source credentials in *Transform data → Data source settings* only if you want to refresh from your local database.

---

## Data Source & License

* **Dataset:** [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) (Olist & André Sionek, Kaggle)
* **Data License:** [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/) (Attribution-NonCommercial-ShareAlike 4.0 International)

---

## Author

**Muhammad Rizcy**  
Information Systems Student, UIN Syarif Hidayatullah Jakarta  
GitHub: [@MuhammadRizcy](https://github.com/MuhammadRizcy)
