/* =====================================================================
   OMIS 3730 Final Project | Olist Marketplace Database
   Script 01 of 06: Create the normalized (3NF) schema

   Target DBMS : MySQL 8.0 (tested on MySQL Server 8.0.46)
   Run in      : MySQL Workbench (File > Run SQL Script, or open and
                 click the lightning bolt) or the mysql command line.
   Result      : an empty database called olist_marketplace with 12
                 tables, all primary keys, foreign keys, CHECK and
                 UNIQUE constraints, and the indexes used by the
                 analysis queries. Every table and column carries a
                 COMMENT: together they are the data dictionary, which
                 script 06 reads back from INFORMATION_SCHEMA.

   Naming conventions
     tables       plural snake_case (orders is plural because ORDER is
                  a reserved word in SQL)
     pk_<table>   primary key         fk_<child>_<parent>  foreign key
     uq_<table>   unique constraint   chk_<table>_<rule>   CHECK rule
     idx_<table>  secondary index

   Referential actions
     ON DELETE CASCADE   for dependent rows that cannot exist without
                         their parent (shipments, order lines,
                         payments, order-review links)
     ON DELETE RESTRICT  for independent entities (you cannot delete a
                         customer, seller, product or state that is
                         still referenced)
     ON DELETE SET NULL  for the optional product category
     ON UPDATE CASCADE   everywhere, so a corrected key value flows to
                         every child row
   ===================================================================== */

SET NAMES utf8mb4;   -- make the client send and read text as UTF-8 (needed for names such as São Paulo)

DROP DATABASE IF EXISTS olist_marketplace;

CREATE DATABASE olist_marketplace
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_0900_ai_ci;

USE olist_marketplace;


/* ---------------------------------------------------------------------
   1. STATES
   Reference table for Brazil's 27 federative units (26 states plus the
   Federal District) and the IBGE macro-region each belongs to.
   --------------------------------------------------------------------- */
CREATE TABLE states (
    state_code   CHAR(2)      NOT NULL COMMENT 'Two-letter state code, e.g. SP',
    state_name   VARCHAR(30)  NOT NULL COMMENT 'Full state name, e.g. São Paulo',
    region       VARCHAR(12)  NOT NULL COMMENT 'IBGE macro-region: North, Northeast, Central-West, Southeast or South',
    CONSTRAINT pk_states        PRIMARY KEY (state_code),
    CONSTRAINT uq_states_name   UNIQUE (state_name),
    CONSTRAINT chk_states_region
        CHECK (region IN ('North', 'Northeast', 'Central-West', 'Southeast', 'South'))
) COMMENT = 'Brazil federative units (26 states and the Federal District) with their IBGE region';


/* ---------------------------------------------------------------------
   2. ZIP_PREFIXES
   The first five digits of a Brazilian postal code (CEP). Each prefix
   falls inside exactly one state's official CEP range, so
   zip_code_prefix -> state_code is a functional dependency. Storing the
   state here once (instead of in every customer and seller row) removes
   the transitive dependency that caused 35 contradictory seller rows in
   the raw data. CHAR(5), not INT, so prefixes such as 01001 keep their
   leading zero.
   --------------------------------------------------------------------- */
CREATE TABLE zip_prefixes (
    zip_code_prefix  CHAR(5)  NOT NULL COMMENT 'First five digits of a Brazilian postal code (CEP), kept as text',
    state_code       CHAR(2)  NOT NULL COMMENT 'State whose official CEP range contains this prefix',
    CONSTRAINT pk_zip_prefixes        PRIMARY KEY (zip_code_prefix),
    CONSTRAINT fk_zip_prefixes_states FOREIGN KEY (state_code)
        REFERENCES states (state_code)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_zip_prefixes_digits
        CHECK (zip_code_prefix REGEXP '^[0-9]{5}$')
) COMMENT = 'Postal code prefixes; each prefix lies in exactly one state';


/* ---------------------------------------------------------------------
   3. CUSTOMERS
   One row per real person (Olist's customer_unique_id). Olist also
   issues a separate customer_id for every order; that id is one-to-one
   with order_id, so it adds nothing and is not stored. The delivery
   address belongs to the order, because the same person can ship to
   different addresses (250 customers did).
   --------------------------------------------------------------------- */
CREATE TABLE customers (
    customer_unique_id  CHAR(32)  NOT NULL COMMENT 'Olist id for one real person (one row per customer)',
    CONSTRAINT pk_customers PRIMARY KEY (customer_unique_id)
) COMMENT = 'Customers, one row per real person';


/* ---------------------------------------------------------------------
   4. SELLERS
   Merchants that sell through the Olist marketplace. The seller's state
   is not stored here; it is found through zip_prefixes.
   --------------------------------------------------------------------- */
CREATE TABLE sellers (
    seller_id        CHAR(32)     NOT NULL COMMENT 'Anonymized Olist seller id',
    zip_code_prefix  CHAR(5)      NOT NULL COMMENT 'Seller location; the state comes from zip_prefixes',
    city             VARCHAR(50)  NOT NULL COMMENT 'Seller city as recorded by Olist',
    CONSTRAINT pk_sellers     PRIMARY KEY (seller_id),
    CONSTRAINT fk_sellers_zip FOREIGN KEY (zip_code_prefix)
        REFERENCES zip_prefixes (zip_code_prefix)
        ON UPDATE CASCADE ON DELETE RESTRICT
) COMMENT = 'Merchants selling through the Olist marketplace';


/* ---------------------------------------------------------------------
   5. CATEGORIES
   Product categories. The Portuguese name is the natural key used by
   the source data; the English name is an alternate key.
   --------------------------------------------------------------------- */
CREATE TABLE categories (
    category_name          VARCHAR(50)  NOT NULL COMMENT 'Portuguese category name used by Olist (natural key)',
    category_name_english  VARCHAR(50)  NOT NULL COMMENT 'English category name',
    CONSTRAINT pk_categories         PRIMARY KEY (category_name),
    CONSTRAINT uq_categories_english UNIQUE (category_name_english)
) COMMENT = 'Product categories in Portuguese and English';


/* ---------------------------------------------------------------------
   6. PRODUCTS
   Category is optional (610 products have none in the source data).
   Dimension columns are nullable because the source leaves a few blank.
   --------------------------------------------------------------------- */
CREATE TABLE products (
    product_id          CHAR(32)           NOT NULL COMMENT 'Anonymized Olist product id',
    category_name       VARCHAR(50)        NULL COMMENT 'Product category; NULL for the 610 uncategorized products',
    name_length         SMALLINT UNSIGNED  NULL COMMENT 'Characters in the product name',
    description_length  SMALLINT UNSIGNED  NULL COMMENT 'Characters in the product description',
    photos_qty          TINYINT UNSIGNED   NULL COMMENT 'Number of photos on the listing',
    weight_g            INT UNSIGNED       NULL COMMENT 'Package weight in grams',
    length_cm           SMALLINT UNSIGNED  NULL COMMENT 'Package length in cm',
    height_cm           SMALLINT UNSIGNED  NULL COMMENT 'Package height in cm',
    width_cm            SMALLINT UNSIGNED  NULL COMMENT 'Package width in cm',
    CONSTRAINT pk_products            PRIMARY KEY (product_id),
    CONSTRAINT fk_products_categories FOREIGN KEY (category_name)
        REFERENCES categories (category_name)
        ON UPDATE CASCADE ON DELETE SET NULL
) COMMENT = 'Products listed on Olist';


/* ---------------------------------------------------------------------
   7. ORDERS
   One row per order. Business rules enforced with CHECK:
     - status must be one of Olist's eight order states
     - an order cannot be approved or delivered before it was placed
   carrier_handoff_ts is deliberately NOT checked against purchase_ts:
   166 source orders record a hand-off before the purchase time. They
   are kept as recorded and flagged in script 03.
   --------------------------------------------------------------------- */
CREATE TABLE orders (
    order_id                  CHAR(32)     NOT NULL COMMENT 'Anonymized Olist order id',
    customer_unique_id        CHAR(32)     NOT NULL COMMENT 'The customer who placed the order',
    delivery_zip_code_prefix  CHAR(5)      NOT NULL COMMENT 'Postal prefix of the delivery address; the state comes from zip_prefixes',
    delivery_city             VARCHAR(50)  NOT NULL COMMENT 'Delivery city',
    order_status              VARCHAR(12)  NOT NULL COMMENT 'One of eight Olist order states, e.g. delivered or canceled',
    purchase_ts               DATETIME     NOT NULL COMMENT 'When the customer placed the order',
    approved_ts               DATETIME     NULL COMMENT 'When the payment was approved',
    carrier_handoff_ts        DATETIME     NULL COMMENT 'When the parcel reached the carrier',
    delivered_ts              DATETIME     NULL COMMENT 'When the customer received the parcel',
    estimated_delivery_date   DATE         NOT NULL COMMENT 'Delivery date promised to the customer at checkout',
    CONSTRAINT pk_orders           PRIMARY KEY (order_id),
    CONSTRAINT fk_orders_customers FOREIGN KEY (customer_unique_id)
        REFERENCES customers (customer_unique_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_orders_zip       FOREIGN KEY (delivery_zip_code_prefix)
        REFERENCES zip_prefixes (zip_code_prefix)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_orders_status CHECK (order_status IN
        ('created', 'approved', 'invoiced', 'processing',
         'shipped', 'delivered', 'canceled', 'unavailable')),
    CONSTRAINT chk_orders_approved  CHECK (approved_ts  IS NULL OR approved_ts  >= purchase_ts),
    CONSTRAINT chk_orders_delivered CHECK (delivered_ts IS NULL OR delivered_ts >= purchase_ts)
) COMMENT = 'Orders, one row per order, with the delivery promise and its time stamps';

CREATE INDEX idx_orders_purchase_ts ON orders (purchase_ts);
CREATE INDEX idx_orders_status      ON orders (order_status);


/* ---------------------------------------------------------------------
   8. SHIPMENTS
   The part of an order fulfilled by one seller. The shipping limit (the
   deadline for handing the parcel to the carrier) depends on the
   (order, seller) pair, not on each unit, so it lives here once.
   --------------------------------------------------------------------- */
CREATE TABLE shipments (
    order_id           CHAR(32)  NOT NULL COMMENT 'The order this shipment belongs to',
    seller_id          CHAR(32)  NOT NULL COMMENT 'The seller fulfilling this part of the order',
    shipping_limit_ts  DATETIME  NOT NULL COMMENT 'Deadline for the seller to hand the parcel to the carrier',
    CONSTRAINT pk_shipments         PRIMARY KEY (order_id, seller_id),
    CONSTRAINT fk_shipments_orders  FOREIGN KEY (order_id)
        REFERENCES orders (order_id)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_shipments_sellers FOREIGN KEY (seller_id)
        REFERENCES sellers (seller_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
) COMMENT = 'The part of an order fulfilled by one seller (order x seller)';


/* ---------------------------------------------------------------------
   9. ORDER_LINES
   One row per product per shipment. The source file repeats a row for
   every unit bought; because (order, seller, product) determines the
   price and freight, those repeats are collapsed into a quantity.
   Line revenue   = quantity * unit_price
   Line freight   = quantity * unit_freight
   --------------------------------------------------------------------- */
CREATE TABLE order_lines (
    order_id      CHAR(32)           NOT NULL COMMENT 'Order of this line; with seller_id it points to the shipment',
    seller_id     CHAR(32)           NOT NULL COMMENT 'Seller of this line',
    product_id    CHAR(32)           NOT NULL COMMENT 'Product bought',
    quantity      SMALLINT UNSIGNED  NOT NULL COMMENT 'Units of the product in this shipment',
    unit_price    DECIMAL(10,2)      NOT NULL COMMENT 'Price per unit in BRL (R$), freight excluded',
    unit_freight  DECIMAL(10,2)      NOT NULL COMMENT 'Freight per unit in BRL (R$)',
    CONSTRAINT pk_order_lines           PRIMARY KEY (order_id, seller_id, product_id),
    CONSTRAINT fk_order_lines_shipments FOREIGN KEY (order_id, seller_id)
        REFERENCES shipments (order_id, seller_id)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_order_lines_products  FOREIGN KEY (product_id)
        REFERENCES products (product_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_order_lines_quantity CHECK (quantity >= 1),
    CONSTRAINT chk_order_lines_price    CHECK (unit_price > 0),
    CONSTRAINT chk_order_lines_freight  CHECK (unit_freight >= 0)
) COMMENT = 'One row per product per shipment (shipment x product)';


/* ---------------------------------------------------------------------
   10. PAYMENTS
   Weak entity: identified by its order plus a sequence number, because
   one order can be split across several payment methods (up to 29).
   --------------------------------------------------------------------- */
CREATE TABLE payments (
    order_id            CHAR(32)          NOT NULL COMMENT 'The order paid for',
    payment_sequential  TINYINT UNSIGNED  NOT NULL COMMENT 'Sequence number of the payment within the order',
    payment_type        VARCHAR(12)       NOT NULL COMMENT 'credit_card, boleto, voucher, debit_card or not_defined',
    installments        TINYINT UNSIGNED  NOT NULL COMMENT 'Number of installments chosen',
    payment_value       DECIMAL(10,2)     NOT NULL COMMENT 'Amount paid in BRL (R$)',
    CONSTRAINT pk_payments        PRIMARY KEY (order_id, payment_sequential),
    CONSTRAINT fk_payments_orders FOREIGN KEY (order_id)
        REFERENCES orders (order_id)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT chk_payments_type CHECK (payment_type IN
        ('credit_card', 'boleto', 'voucher', 'debit_card', 'not_defined')),
    CONSTRAINT chk_payments_value CHECK (payment_value >= 0)
) COMMENT = 'Payments; weak entity identified by order_id plus payment_sequential';


/* ---------------------------------------------------------------------
   11. REVIEWS
   One row per review. In the source file a review that covered several
   orders was copied once per order, so review_id alone determined the
   score and comments while the key was (review_id, order_id): a
   partial dependency (2NF violation). The review now lives here once.
   --------------------------------------------------------------------- */
CREATE TABLE reviews (
    review_id        CHAR(32)          NOT NULL COMMENT 'Anonymized Olist review id',
    review_score     TINYINT UNSIGNED  NOT NULL COMMENT 'Customer rating from 1 to 5 stars',
    comment_title    VARCHAR(50)       NULL COMMENT 'Review title, optional (Portuguese)',
    comment_message  VARCHAR(255)      NULL COMMENT 'Review text, optional (Portuguese)',
    created_ts       DATETIME          NOT NULL COMMENT 'When the satisfaction survey was sent',
    answered_ts      DATETIME          NOT NULL COMMENT 'When the customer answered the survey',
    CONSTRAINT pk_reviews        PRIMARY KEY (review_id),
    CONSTRAINT chk_reviews_score CHECK (review_score BETWEEN 1 AND 5),
    CONSTRAINT chk_reviews_dates CHECK (answered_ts >= created_ts)
) COMMENT = 'Customer satisfaction reviews, one row per review';


/* ---------------------------------------------------------------------
   12. ORDER_REVIEWS
   Associative entity resolving the many-to-many relationship between
   orders and reviews: one review can cover several orders, and a few
   orders received more than one review.
   --------------------------------------------------------------------- */
CREATE TABLE order_reviews (
    order_id   CHAR(32)  NOT NULL COMMENT 'The order being reviewed',
    review_id  CHAR(32)  NOT NULL COMMENT 'The review that covers the order',
    CONSTRAINT pk_order_reviews         PRIMARY KEY (order_id, review_id),
    CONSTRAINT fk_order_reviews_orders  FOREIGN KEY (order_id)
        REFERENCES orders (order_id)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_order_reviews_reviews FOREIGN KEY (review_id)
        REFERENCES reviews (review_id)
        ON UPDATE CASCADE ON DELETE CASCADE
) COMMENT = 'Links orders and reviews (order x review)';

/* Done. Next: run A_build_from_kaggle_csv.sql to fill the tables from the Kaggle files. */
