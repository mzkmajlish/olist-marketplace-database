# Olist marketplace database

![Cover slide: Keeping the delivery promise. One stripe per day of orders from January 2017 to August 2018, shaded by the share that arrived after the promised date, with red bands at Black Friday 2017 and in early 2018](images/cover.png)

A 12-table MySQL database built from Olist's 99,441 public orders (Brazil, 2016 to 2018), and the SQL that answers where Olist should act first. This is the version I built for our final group project in OMIS 3730 (Database Management) at Schulich, Fall 2026.

The short answer is late deliveries. The 6.8% of delivered orders that miss their promised date average 2.27 stars, against 4.29 for orders that arrive on time.

I picked Olist because the data is real. Every order is time-stamped from purchase to delivery and 99% of them have a customer review, so late deliveries can be tied straight to ratings. It also comes as flat files with no keys, so the database had to be designed before anything could be queried.

![Entity relationship diagram](erd/ERD.png)

## What it does

- Takes the 8 raw Kaggle files and normalizes them into 12 tables in third normal form, with 38 named constraints and 750,716 rows loaded with every foreign key and CHECK rule switched on.
- Checks the data: row counts, money reconciliation, orphan checks, known quirks in the source, and eight constraint tests that are rolled back afterwards.
- Answers 11 business questions in 20 result sets, with joins, subqueries, window functions and three analysis views.
- Adds an operations layer: triggers on seller hand-offs, an order status audit log, a weekly on-time report as a stored procedure, an index checked with EXPLAIN, and two database roles.

## What we found

- Sales grew eightfold through November 2017 and then stopped growing. No month in 2018 beat that peak.
- Olist breaks its delivery promise on about one order in 15, and a late order costs about two stars.
- When a seller misses the shipping deadline, the order is about four times as likely to arrive late. 62 sellers miss it 20% of the time or more.
- Seller hand-offs, Rio de Janeiro and the Northeast together touch 60.1% of late shipments.
- Only 3.0% of customers ever ordered a second time, and a five-star first order barely changes that.
- Taking out late deliveries would lift the average rating from 4.16 to 4.29.

![Monthly sales from January 2017 to August 2018](images/sales_by_month.png)

![Average review score by how many days early or late the order arrived](images/ratings_by_delivery_timing.png)

![Share of deliveries that arrived late in each state: the Northeast and Rio de Janeiro run late, São Paulo is the benchmark](images/late_deliveries_by_state.png)

The [report (PDF)](docs/Olist_Marketplace_Database_Report.pdf) walks through the design, the normalization, the key queries and the recommendations. The [slides (PDF)](docs/Keeping_the_Delivery_Promise_Slides.pdf) tell the same story as our class presentation, redesigned for this repo. The stripes on the cover are built from the orders themselves: one stripe per day, shaded by how many of that day's orders arrived late.

## Running it

Tested end to end on MySQL Server 8.0.46, starting from the raw Kaggle files. Any MySQL 8.0 server should work.

1. Download the [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) from Kaggle and unzip it into one folder. Use the files as they come: if Excel opens and re-saves them, it strips the leading zeros from the zip codes and the load stops on a CHECK rule.
2. Run `sql/01_create_schema.sql`.
3. In `sql/A_build_from_kaggle_csv.sql`, replace every `C:/olist/` with your folder (forward slashes, even on Windows). Turn on `local_infile` with `SET GLOBAL local_infile = 1;`, and in MySQL Workbench add `OPT_LOCAL_INFILE=1` under Edit Connection > Advanced > Others. Then run the script. It loads the raw files, tests the functional dependencies behind the design and fills the 12 tables.
4. Run `03_data_quality_checks.sql`, `04_views.sql`, `05_business_questions.sql` and `06_operations.sql`, in that order.

Scripts 03, 05 and 06 should match the files in `results` line for line. The one exception is the row estimate on the full table scan EXPLAIN in script 06, which MySQL works out again on every run. Script 06 creates two roles, so run it as root or another account that can CREATE ROLE. It doesn't create any user accounts or passwords. If a long query drops with error 2013 in Workbench, raise Edit > Preferences > SQL Editor > DBMS connection read timeout to 600 seconds.

## Live demo

The three queries we ran live in class are in [`demo/demo_queries.sql`](demo/demo_queries.sql): late delivery against review score, how concentrated sales are among sellers, and the weekly on-time report procedure (`CALL sp_delivery_report`). A 2.5-minute screen recording of the run is in [`demo/olist_query_demo.mp4`](demo/olist_query_demo.mp4). Set the database up as above first, through `06_operations.sql`.

## What's in here

| Path | What it is |
|---|---|
| `sql/01_create_schema.sql` | Creates the `olist_marketplace` database: 12 tables, 38 named constraints and 2 extra indexes |
| `sql/A_build_from_kaggle_csv.sql` | Loads the 8 Kaggle files into staging, tests the dependencies and moves the data into the 3NF tables |
| `sql/03_data_quality_checks.sql` | Row counts, money reconciliation, orphan checks, source quirks and 8 constraint tests, all rolled back |
| `sql/04_views.sql` | The three analysis views: `v_order_review`, `v_order_facts` and `v_shipment_facts` |
| `sql/05_business_questions.sql` | The 11 business questions, in 20 result sets |
| `sql/06_operations.sql` | Hand-off triggers, the status audit log, the weekly report procedure `sp_delivery_report`, an index checked with EXPLAIN, two roles, five rolled-back tests and the data dictionary |
| `erd/` | The entity relationship diagram in crow's foot notation, as PNG and SVG |
| `results/` | Saved output of scripts 03, 05 and 06 |
| `images/` | The cover and three slides from the deck, used in this README |
| `docs/` | The written report and the slides |
| `demo/` | The live-demo queries and a screen recording of the demo |

## Data

Olist, Brazilian E-Commerce Public Dataset by Olist, on Kaggle under CC BY-NC-SA 4.0. Postal code ranges by state come from Correios (as listed by Mercos) and regions from IBGE. The original load script, `02_load_data.sql`, is 75 MB of INSERT statements, so it isn't in this repo, which is why the numbering goes from 01 to 03. Script A rebuilds the same 750,716 rows from the Kaggle files.

## Team

OMIS 3730 B, Section B Final Project Group 2: Md Zihan Khan Majlish, Sumit Kumar, Ziad Omran and Nyle Rafiq. Instructor: Prof. Guangrui (Kayla) Li.
