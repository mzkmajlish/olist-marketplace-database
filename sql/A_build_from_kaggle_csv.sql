/* =====================================================================
   OMIS 3730 Final Project | Olist Marketplace Database
   Appendix script A: build the database from the original Kaggle CSVs

   In this repo, this script fills the database. (The submission also
   had 02_load_data.sql, a 75 MB file of INSERT statements that is not
   included here.) It also documents, in SQL, exactly how the raw Olist
   files were checked and normalized, so every design decision in the
   report can be reproduced.

   What it does
     Part 1  lands the 8 raw CSV files in a staging database, as-is
     Part 2  tests the functional dependencies behind the design
     Part 3  moves the data into the 3NF schema with INSERT ... SELECT

   Before running
     1. Run 01_create_schema.sql first (it creates olist_marketplace).
     2. Download "Brazilian E-Commerce Public Dataset by Olist" from
        Kaggle (kaggle.com/datasets/olistbr/brazilian-ecommerce) and
        unzip it into one folder.
     3. Replace every C:/olist/ below with that folder (use forward
        slashes, even on Windows).
     4. LOAD DATA LOCAL needs local_infile switched on:
          server : SET GLOBAL local_infile = 1;   (as root)
          Workbench: Edit Connection > Advanced > Others, add the line
                     OPT_LOCAL_INFILE=1
   ===================================================================== */


/* =====================================================================
   PART 1. Land the raw files in a staging database
   Every column is kept exactly as delivered (dates as text) so the
   checks in Part 2 test the source, not a cleaned copy.
   ===================================================================== */

SET NAMES utf8mb4;   -- the file is UTF-8; this keeps accented names such as São Paulo intact

DROP DATABASE IF EXISTS olist_staging;
CREATE DATABASE olist_staging CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE olist_staging;

CREATE TABLE stg_customers (
    customer_id               CHAR(32),
    customer_unique_id        CHAR(32),
    customer_zip_code_prefix  CHAR(5),
    customer_city             VARCHAR(50),
    customer_state            CHAR(2)
);
CREATE TABLE stg_sellers (
    seller_id                 CHAR(32),
    seller_zip_code_prefix    CHAR(5),
    seller_city               VARCHAR(50),
    seller_state              CHAR(2)
);
CREATE TABLE stg_orders (
    order_id                       CHAR(32),
    customer_id                    CHAR(32),
    order_status                   VARCHAR(12),
    order_purchase_timestamp       VARCHAR(19),
    order_approved_at              VARCHAR(19),
    order_delivered_carrier_date   VARCHAR(19),
    order_delivered_customer_date  VARCHAR(19),
    order_estimated_delivery_date  VARCHAR(19)
);
CREATE TABLE stg_order_items (
    order_id             CHAR(32),
    order_item_id        SMALLINT,
    product_id           CHAR(32),
    seller_id            CHAR(32),
    shipping_limit_date  VARCHAR(19),
    price                DECIMAL(10,2),
    freight_value        DECIMAL(10,2)
);
CREATE TABLE stg_order_payments (
    order_id              CHAR(32),
    payment_sequential    SMALLINT,
    payment_type          VARCHAR(12),
    payment_installments  SMALLINT,
    payment_value         DECIMAL(10,2)
);
CREATE TABLE stg_order_reviews (
    review_id                CHAR(32),
    order_id                 CHAR(32),
    review_score             TINYINT,
    review_comment_title     VARCHAR(100),
    review_comment_message   VARCHAR(500),
    review_creation_date     VARCHAR(19),
    review_answer_timestamp  VARCHAR(19)
);
CREATE TABLE stg_products (
    product_id                  CHAR(32),
    product_category_name       VARCHAR(60),
    product_name_lenght         VARCHAR(10),
    product_description_lenght  VARCHAR(10),
    product_photos_qty          VARCHAR(10),
    product_weight_g            VARCHAR(10),
    product_length_cm           VARCHAR(10),
    product_height_cm           VARCHAR(10),
    product_width_cm            VARCHAR(10)
);
CREATE TABLE stg_category_translation (
    product_category_name          VARCHAR(60),
    product_category_name_english  VARCHAR(60)
);

/* Official CEP (postal code) ranges by state, published by Correios.
   Used to find the one correct state for every 5-digit zip prefix. */
CREATE TABLE cep_ranges (
    state_code  CHAR(2),
    cep_start   CHAR(5),
    cep_end     CHAR(5)
);
INSERT INTO cep_ranges (state_code, cep_start, cep_end) VALUES
('SP','01000','19999'), ('RJ','20000','28999'), ('ES','29000','29999'),
('MG','30000','39999'), ('BA','40000','48999'), ('SE','49000','49999'),
('PE','50000','56999'), ('AL','57000','57999'), ('PB','58000','58999'),
('RN','59000','59999'), ('CE','60000','63999'), ('PI','64000','64999'),
('MA','65000','65999'), ('PA','66000','68899'), ('AP','68900','68999'),
('AM','69000','69299'), ('RR','69300','69399'), ('AM','69400','69899'),
('AC','69900','69999'), ('DF','70000','72799'), ('GO','72800','72999'),
('DF','73000','73699'), ('GO','73700','76799'), ('RO','76800','76999'),
('TO','77000','77999'), ('MT','78000','78899'), ('MS','79000','79999'),
('PR','80000','87999'), ('SC','88000','89999'), ('RS','90000','99999');

/* Load the CSV files. All Olist files are comma separated with a header
   row; text is wrapped in double quotes. The category file uses Windows
   line endings (\r\n); the others use \n. */
LOAD DATA LOCAL INFILE 'C:/olist/olist_customers_dataset.csv'
    INTO TABLE stg_customers
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/olist_sellers_dataset.csv'
    INTO TABLE stg_sellers
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/olist_orders_dataset.csv'
    INTO TABLE stg_orders
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/olist_order_items_dataset.csv'
    INTO TABLE stg_order_items
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/olist_order_payments_dataset.csv'
    INTO TABLE stg_order_payments
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/olist_order_reviews_dataset.csv'
    INTO TABLE stg_order_reviews
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/olist_products_dataset.csv'
    INTO TABLE stg_products
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\n' IGNORE 1 LINES;

LOAD DATA LOCAL INFILE 'C:/olist/product_category_name_translation.csv'
    INTO TABLE stg_category_translation
    FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
    LINES TERMINATED BY '\r\n' IGNORE 1 LINES;

/* Row counts should be: customers 99,441 | sellers 3,095 | orders 99,441
   | order_items 112,650 | payments 103,886 | reviews 99,224
   | products 32,951 | category translations 71 */
SELECT 'stg_customers' AS staging_table, COUNT(*) AS row_count FROM stg_customers
UNION ALL SELECT 'stg_sellers',              COUNT(*) FROM stg_sellers
UNION ALL SELECT 'stg_orders',               COUNT(*) FROM stg_orders
UNION ALL SELECT 'stg_order_items',          COUNT(*) FROM stg_order_items
UNION ALL SELECT 'stg_order_payments',       COUNT(*) FROM stg_order_payments
UNION ALL SELECT 'stg_order_reviews',        COUNT(*) FROM stg_order_reviews
UNION ALL SELECT 'stg_products',             COUNT(*) FROM stg_products
UNION ALL SELECT 'stg_category_translation', COUNT(*) FROM stg_category_translation;


/* =====================================================================
   PART 2. Normalization evidence: test the functional dependencies
   A dependency X -> Y holds when no value of X appears with two
   different values of Y. Each query counts the X values that break it.
   ===================================================================== */

/* 2.1  Reviews. Source key is (review_id, order_id).
        Does review_id alone determine the review's content?
        Expected: 0 violations, so the content depends on only part of
        the key (partial dependency, a 2NF violation). */
SELECT COUNT(*) AS fd_violations_review_id
FROM (
    SELECT review_id
    FROM stg_order_reviews
    GROUP BY review_id
    HAVING COUNT(DISTINCT review_score) > 1
        OR COUNT(DISTINCT COALESCE(review_comment_title, '')) > 1
        OR COUNT(DISTINCT COALESCE(review_comment_message, '')) > 1
        OR COUNT(DISTINCT review_creation_date) > 1
        OR COUNT(DISTINCT review_answer_timestamp) > 1
) AS broken;

/* ...and how much redundancy that caused.
   Expected: 789 reviews stored on 1,603 rows. */
SELECT COUNT(*) AS reviews_stored_more_than_once,
       SUM(copies) AS rows_involved
FROM (
    SELECT review_id, COUNT(*) AS copies
    FROM stg_order_reviews
    GROUP BY review_id
    HAVING COUNT(*) > 1
) AS repeated;

/* 2.2  Order items. Source key is (order_id, order_item_id).
        Does (order_id, seller_id) determine the shipping limit date?
        Expected: 0 violations (transitive dependency, a 3NF violation). */
SELECT COUNT(*) AS fd_violations_shipping_limit
FROM (
    SELECT order_id, seller_id
    FROM stg_order_items
    GROUP BY order_id, seller_id
    HAVING COUNT(DISTINCT shipping_limit_date) > 1
) AS broken;

/* 2.3  Does (order_id, seller_id, product_id) determine price and freight?
        Expected: 0 violations, so repeated unit rows can become a quantity.
        112,650 unit rows collapse into 102,425 order lines. */
SELECT COUNT(*) AS fd_violations_price_freight
FROM (
    SELECT order_id, seller_id, product_id
    FROM stg_order_items
    GROUP BY order_id, seller_id, product_id
    HAVING COUNT(DISTINCT price) > 1
        OR COUNT(DISTINCT freight_value) > 1
) AS broken;

SELECT COUNT(*) AS unit_rows,
       COUNT(DISTINCT order_id, seller_id, product_id) AS order_lines
FROM stg_order_items;

/* 2.4  Zip prefix -> state. The state is stored in every customer and
        seller row. Rows whose stored state contradicts the official CEP
        range are exactly the update anomalies 3NF prevents.
        Expected: 0 customer rows, 35 seller rows. */
SELECT 'customers' AS source_table, COUNT(*) AS rows_with_wrong_state
FROM stg_customers c
JOIN cep_ranges r ON c.customer_zip_code_prefix BETWEEN r.cep_start AND r.cep_end
WHERE c.customer_state <> r.state_code
UNION ALL
SELECT 'sellers', COUNT(*)
FROM stg_sellers s
JOIN cep_ranges r ON s.seller_zip_code_prefix BETWEEN r.cep_start AND r.cep_end
WHERE s.seller_state <> r.state_code;

/* The 35 seller rows (34 of them list a city that confirms the CEP
   state, e.g. "curitiba" stored as SP although Curitiba is in PR). */
SELECT s.seller_id, s.seller_zip_code_prefix, s.seller_city,
       s.seller_state AS stored_state, r.state_code AS state_from_cep
FROM stg_sellers s
JOIN cep_ranges r ON s.seller_zip_code_prefix BETWEEN r.cep_start AND r.cep_end
WHERE s.seller_state <> r.state_code
ORDER BY s.seller_zip_code_prefix;

/* 2.5  Olist's customer_id is one-to-one with order_id (it adds nothing),
        while customer_unique_id identifies the person.
        Expected: 99,441 orders, 99,441 customer_ids, 96,096 people. */
SELECT COUNT(*)                           AS orders,
       COUNT(DISTINCT o.customer_id)      AS customer_ids,
       COUNT(DISTINCT c.customer_unique_id) AS people
FROM stg_orders o
JOIN stg_customers c ON c.customer_id = o.customer_id;

/* 2.6  Categories used by products but missing from the translation
        file. Expected: pc_gamer, portateis_cozinha_e_preparadores_de_alimentos */
SELECT DISTINCT p.product_category_name
FROM stg_products p
LEFT JOIN stg_category_translation t
       ON t.product_category_name = p.product_category_name
WHERE p.product_category_name <> ''
  AND t.product_category_name IS NULL;


/* =====================================================================
   PART 3. Move the data into the normalized schema
   Order matters: parents are filled before children so every foreign
   key is checked as rows arrive.
   ===================================================================== */

USE olist_marketplace;

/* 3.1 States and regions (IBGE). */
INSERT INTO states (state_code, state_name, region) VALUES
('AC','Acre','North'),                 ('AL','Alagoas','Northeast'),
('AM','Amazonas','North'),             ('AP','Amapá','North'),
('BA','Bahia','Northeast'),            ('CE','Ceará','Northeast'),
('DF','Distrito Federal','Central-West'), ('ES','Espírito Santo','Southeast'),
('GO','Goiás','Central-West'),         ('MA','Maranhão','Northeast'),
('MG','Minas Gerais','Southeast'),     ('MS','Mato Grosso do Sul','Central-West'),
('MT','Mato Grosso','Central-West'),   ('PA','Pará','North'),
('PB','Paraíba','Northeast'),          ('PE','Pernambuco','Northeast'),
('PI','Piauí','Northeast'),            ('PR','Paraná','South'),
('RJ','Rio de Janeiro','Southeast'),   ('RN','Rio Grande do Norte','Northeast'),
('RO','Rondônia','North'),             ('RR','Roraima','North'),
('RS','Rio Grande do Sul','South'),    ('SC','Santa Catarina','South'),
('SE','Sergipe','Northeast'),          ('SP','São Paulo','Southeast'),
('TO','Tocantins','North');

/* 3.2 Every zip prefix used by a customer or a seller, with the state
       taken from the official CEP range (this corrects the 35 seller
       rows found in 2.4). */
INSERT INTO zip_prefixes (zip_code_prefix, state_code)
SELECT z.zip_code_prefix, r.state_code
FROM (
    SELECT customer_zip_code_prefix AS zip_code_prefix FROM olist_staging.stg_customers
    UNION
    SELECT seller_zip_code_prefix FROM olist_staging.stg_sellers
) AS z
JOIN olist_staging.cep_ranges r
  ON z.zip_code_prefix BETWEEN r.cep_start AND r.cep_end;

/* 3.3 One customer row per person. */
INSERT INTO customers (customer_unique_id)
SELECT DISTINCT customer_unique_id
FROM olist_staging.stg_customers;

/* 3.4 Sellers (state now comes from zip_prefixes). */
INSERT INTO sellers (seller_id, zip_code_prefix, city)
SELECT seller_id, seller_zip_code_prefix, seller_city
FROM olist_staging.stg_sellers;

/* 3.5 Categories: the 71 translated names plus the 2 the file missed. */
INSERT INTO categories (category_name, category_name_english)
SELECT product_category_name, product_category_name_english
FROM olist_staging.stg_category_translation;

INSERT INTO categories (category_name, category_name_english) VALUES
('pc_gamer', 'pc_gamer'),
('portateis_cozinha_e_preparadores_de_alimentos', 'kitchen_portables_and_food_preparers');

/* 3.6 Products (source column typos "lenght" fixed; blanks become NULL). */
INSERT INTO products (product_id, category_name, name_length, description_length,
                      photos_qty, weight_g, length_cm, height_cm, width_cm)
SELECT product_id,
       NULLIF(product_category_name, ''),
       NULLIF(product_name_lenght, ''),
       NULLIF(product_description_lenght, ''),
       NULLIF(product_photos_qty, ''),
       NULLIF(product_weight_g, ''),
       NULLIF(product_length_cm, ''),
       NULLIF(product_height_cm, ''),
       NULLIF(product_width_cm, '')
FROM olist_staging.stg_products;

/* 3.7 Orders, joined to the per-order customer record to pick up the
       person (customer_unique_id) and the delivery address. */
INSERT INTO orders (order_id, customer_unique_id, delivery_zip_code_prefix, delivery_city,
                    order_status, purchase_ts, approved_ts, carrier_handoff_ts,
                    delivered_ts, estimated_delivery_date)
SELECT o.order_id,
       c.customer_unique_id,
       c.customer_zip_code_prefix,
       c.customer_city,
       o.order_status,
       o.order_purchase_timestamp,
       NULLIF(o.order_approved_at, ''),
       NULLIF(o.order_delivered_carrier_date, ''),
       NULLIF(o.order_delivered_customer_date, ''),
       DATE(o.order_estimated_delivery_date)
FROM olist_staging.stg_orders o
JOIN olist_staging.stg_customers c ON c.customer_id = o.customer_id;

/* 3.8 Shipments: one row per (order, seller). */
INSERT INTO shipments (order_id, seller_id, shipping_limit_ts)
SELECT DISTINCT order_id, seller_id, shipping_limit_date
FROM olist_staging.stg_order_items;

/* 3.9 Order lines: unit rows collapsed into a quantity. MAX() simply
       picks the single price/freight value proven in check 2.3. */
INSERT INTO order_lines (order_id, seller_id, product_id, quantity, unit_price, unit_freight)
SELECT order_id, seller_id, product_id,
       COUNT(*)           AS quantity,
       MAX(price)         AS unit_price,
       MAX(freight_value) AS unit_freight
FROM olist_staging.stg_order_items
GROUP BY order_id, seller_id, product_id;

/* 3.10 Payments. */
INSERT INTO payments (order_id, payment_sequential, payment_type, installments, payment_value)
SELECT order_id, payment_sequential, payment_type, payment_installments, payment_value
FROM olist_staging.stg_order_payments;

/* 3.11 Reviews: one row per review_id (content proven identical in 2.1). */
INSERT INTO reviews (review_id, review_score, comment_title, comment_message, created_ts, answered_ts)
SELECT review_id,
       MAX(review_score),
       MAX(NULLIF(review_comment_title, '')),
       MAX(NULLIF(review_comment_message, '')),
       MAX(review_creation_date),
       MAX(review_answer_timestamp)
FROM olist_staging.stg_order_reviews
GROUP BY review_id;

/* 3.12 Which review belongs to which order. */
INSERT INTO order_reviews (order_id, review_id)
SELECT DISTINCT order_id, review_id
FROM olist_staging.stg_order_reviews;

/* Final row counts (compare with 03_data_quality_checks.sql). */
SELECT 'states' AS table_name, COUNT(*) AS row_count FROM states
UNION ALL SELECT 'zip_prefixes',  COUNT(*) FROM zip_prefixes
UNION ALL SELECT 'customers',     COUNT(*) FROM customers
UNION ALL SELECT 'sellers',       COUNT(*) FROM sellers
UNION ALL SELECT 'categories',    COUNT(*) FROM categories
UNION ALL SELECT 'products',      COUNT(*) FROM products
UNION ALL SELECT 'orders',        COUNT(*) FROM orders
UNION ALL SELECT 'shipments',     COUNT(*) FROM shipments
UNION ALL SELECT 'order_lines',   COUNT(*) FROM order_lines
UNION ALL SELECT 'payments',      COUNT(*) FROM payments
UNION ALL SELECT 'reviews',       COUNT(*) FROM reviews
UNION ALL SELECT 'order_reviews', COUNT(*) FROM order_reviews;
