/* =====================================================================
   OMIS 3730 Final Project | Olist Marketplace Database
   Script 03 of 06: Data quality and integrity checks

   Run AFTER scripts 01 and A (the data load). It changes nothing:
   every test that tries to write is rolled back.

   Part 1  row counts against the expected totals (PASS / FAIL)
   Part 2  referential integrity, re-checked with anti-joins
   Part 3  known quirks in the source data that were kept and flagged
   Part 4  live constraint tests: 8 invalid writes that the schema must
           reject, each reported as PASS when MySQL blocks it
   ===================================================================== */

SET NAMES utf8mb4;
USE olist_marketplace;


/* ---------------------------------------------------------------------
   PART 1. Row counts
   --------------------------------------------------------------------- */
SELECT t.table_name, t.expected_rows, t.actual_rows,
       CASE WHEN t.expected_rows = t.actual_rows THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
          SELECT 'states'        AS table_name,     27 AS expected_rows, (SELECT COUNT(*) FROM states)        AS actual_rows
UNION ALL SELECT 'zip_prefixes',                 15078,                  (SELECT COUNT(*) FROM zip_prefixes)
UNION ALL SELECT 'customers',                    96096,                  (SELECT COUNT(*) FROM customers)
UNION ALL SELECT 'sellers',                       3095,                  (SELECT COUNT(*) FROM sellers)
UNION ALL SELECT 'categories',                      73,                  (SELECT COUNT(*) FROM categories)
UNION ALL SELECT 'products',                     32951,                  (SELECT COUNT(*) FROM products)
UNION ALL SELECT 'orders',                       99441,                  (SELECT COUNT(*) FROM orders)
UNION ALL SELECT 'shipments',                   100010,                  (SELECT COUNT(*) FROM shipments)
UNION ALL SELECT 'order_lines',                 102425,                  (SELECT COUNT(*) FROM order_lines)
UNION ALL SELECT 'payments',                    103886,                  (SELECT COUNT(*) FROM payments)
UNION ALL SELECT 'reviews',                      98410,                  (SELECT COUNT(*) FROM reviews)
UNION ALL SELECT 'order_reviews',                99224,                  (SELECT COUNT(*) FROM order_reviews)
) AS t;

/* Money reconciles with the source files: units 112,650;
   goods R$13,591,643.70; freight R$2,251,909.54; payments R$16,008,872.12 */
SELECT (SELECT SUM(quantity)                FROM order_lines) AS units_sold,
       (SELECT SUM(quantity * unit_price)   FROM order_lines) AS goods_value_brl,
       (SELECT SUM(quantity * unit_freight) FROM order_lines) AS freight_value_brl,
       (SELECT SUM(payment_value)           FROM payments)    AS payments_brl;


/* ---------------------------------------------------------------------
   PART 2. Referential integrity (every count must be 0)
   The foreign keys already guarantee this; the anti-joins prove it.
   --------------------------------------------------------------------- */
SELECT 'orders without a customer'   AS check_name, COUNT(*) AS violations
FROM orders o LEFT JOIN customers c ON c.customer_unique_id = o.customer_unique_id
WHERE c.customer_unique_id IS NULL
UNION ALL
SELECT 'order lines without a shipment', COUNT(*)
FROM order_lines ol LEFT JOIN shipments sh
       ON sh.order_id = ol.order_id AND sh.seller_id = ol.seller_id
WHERE sh.order_id IS NULL
UNION ALL
SELECT 'order lines without a product', COUNT(*)
FROM order_lines ol LEFT JOIN products p ON p.product_id = ol.product_id
WHERE p.product_id IS NULL
UNION ALL
SELECT 'shipments without a seller', COUNT(*)
FROM shipments sh LEFT JOIN sellers s ON s.seller_id = sh.seller_id
WHERE s.seller_id IS NULL
UNION ALL
SELECT 'payments without an order', COUNT(*)
FROM payments p LEFT JOIN orders o ON o.order_id = p.order_id
WHERE o.order_id IS NULL
UNION ALL
SELECT 'review links without a review', COUNT(*)
FROM order_reviews orv LEFT JOIN reviews r ON r.review_id = orv.review_id
WHERE r.review_id IS NULL
UNION ALL
SELECT 'zip prefixes outside a valid state', COUNT(*)
FROM zip_prefixes z LEFT JOIN states s ON s.state_code = z.state_code
WHERE s.state_code IS NULL
UNION ALL
SELECT 'reviews not linked to any order', COUNT(*)
FROM reviews r LEFT JOIN order_reviews orv ON orv.review_id = r.review_id
WHERE orv.review_id IS NULL;


/* ---------------------------------------------------------------------
   PART 3. Source-data quirks kept as recorded (not errors in the load)
   These are counted so the analysis can exclude them where they would
   distort a metric. Expected counts are shown in each label.
   --------------------------------------------------------------------- */
SELECT 'Orders with no order lines (expected 775)' AS quirk, COUNT(*) AS orders_affected
FROM orders o
WHERE NOT EXISTS (SELECT 1 FROM order_lines ol WHERE ol.order_id = o.order_id)
UNION ALL
SELECT 'Orders with no payment record (expected 1)', COUNT(*)
FROM orders o
WHERE NOT EXISTS (SELECT 1 FROM payments p WHERE p.order_id = o.order_id)
UNION ALL
SELECT 'Orders with no review (expected 768)', COUNT(*)
FROM orders o
WHERE NOT EXISTS (SELECT 1 FROM order_reviews orv WHERE orv.order_id = o.order_id)
UNION ALL
SELECT 'Carrier hand-off logged before purchase (expected 166)', COUNT(*)
FROM orders WHERE carrier_handoff_ts < purchase_ts
UNION ALL
SELECT 'Delivered before carrier hand-off (expected 23)', COUNT(*)
FROM orders WHERE delivered_ts < carrier_handoff_ts
UNION ALL
SELECT 'Status delivered but no delivery date (expected 8)', COUNT(*)
FROM orders WHERE order_status = 'delivered' AND delivered_ts IS NULL
UNION ALL
SELECT 'Delivery date on a non-delivered order (expected 6)', COUNT(*)
FROM orders WHERE order_status <> 'delivered' AND delivered_ts IS NOT NULL
UNION ALL
SELECT 'Payments differ from goods + freight by more than R$1 (expected 249)', COUNT(*)
FROM (
        SELECT ol.order_id,
               SUM(ol.quantity * (ol.unit_price + ol.unit_freight)) AS order_value
        FROM order_lines ol
        GROUP BY ol.order_id
     ) AS v
JOIN (
        SELECT order_id, SUM(payment_value) AS paid
        FROM payments
        GROUP BY order_id
     ) AS p ON p.order_id = v.order_id
WHERE ABS(p.paid - v.order_value) > 1
UNION ALL
SELECT 'Products with no category (expected 610)', COUNT(*)
FROM products WHERE category_name IS NULL
UNION ALL
SELECT 'Products with zero recorded weight (expected 4)', COUNT(*)
FROM products WHERE weight_g = 0
UNION ALL
SELECT 'Card payments recorded with 0 installments (expected 2)', COUNT(*)
FROM payments WHERE installments = 0;


/* ---------------------------------------------------------------------
   PART 4. Live constraint tests
   A stored procedure attempts 8 writes that break a business rule.
   Each is caught by an error handler and recorded; everything is rolled
   back at the end, so the data is untouched. PASS means MySQL rejected
   the bad row, which is what we want.
   (DELIMITER is a client command understood by MySQL Workbench and the
   mysql command line; it lets the procedure body contain semicolons.)
   --------------------------------------------------------------------- */
DROP PROCEDURE IF EXISTS sp_test_constraints;

DELIMITER //
CREATE PROCEDURE sp_test_constraints()
BEGIN
    DECLARE v_order    CHAR(32);
    DECLARE v_customer CHAR(32);
    DECLARE v_zip      CHAR(5);

    /* MEMORY tables ignore ROLLBACK, so the results survive it. */
    DROP TEMPORARY TABLE IF EXISTS constraint_tests;
    CREATE TEMPORARY TABLE constraint_tests (
        test_no      INT,
        rule_tested  VARCHAR(80),
        mysql_said   VARCHAR(255),
        result       VARCHAR(4)
    ) ENGINE = MEMORY;

    /* Test subjects: the first order that has order lines, its customer
       and its delivery zip prefix (all real, so only the rule under test
       can make a statement fail). */
    SELECT o.order_id, o.customer_unique_id, o.delivery_zip_code_prefix
      INTO v_order, v_customer, v_zip
    FROM orders o
    WHERE o.order_id = (SELECT MIN(order_id) FROM order_lines);

    START TRANSACTION;

    /* 1. CHECK: review score must be between 1 and 5 */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (1, 'Review score must be 1 to 5', @msg, 'PASS');
        END;
        INSERT INTO reviews (review_id, review_score, created_ts, answered_ts)
        VALUES ('test0000000000000000000000000001', 6, NOW(), NOW());
        INSERT INTO constraint_tests VALUES (1, 'Review score must be 1 to 5', 'row was accepted', 'FAIL');
    END;

    /* 2. FOREIGN KEY: an order must belong to an existing customer */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (2, 'Order needs an existing customer', @msg, 'PASS');
        END;
        INSERT INTO orders (order_id, customer_unique_id, delivery_zip_code_prefix, delivery_city,
                            order_status, purchase_ts, estimated_delivery_date)
        VALUES ('test0000000000000000000000000002', 'no_such_customer_000000000000000',
                v_zip, 'test city', 'created', NOW(), CURDATE());
        INSERT INTO constraint_tests VALUES (2, 'Order needs an existing customer', 'row was accepted', 'FAIL');
    END;

    /* 3. FOREIGN KEY (RESTRICT): cannot delete a customer who has orders */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (3, 'Cannot delete a customer with orders', @msg, 'PASS');
        END;
        DELETE FROM customers WHERE customer_unique_id = v_customer;
        INSERT INTO constraint_tests VALUES (3, 'Cannot delete a customer with orders', 'row was deleted', 'FAIL');
    END;

    /* 4. CHECK: order status must be one of the eight Olist states */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (4, 'Order status must be a known value', @msg, 'PASS');
        END;
        UPDATE orders SET order_status = 'lost' WHERE order_id = v_order;
        INSERT INTO constraint_tests VALUES (4, 'Order status must be a known value', 'row was updated', 'FAIL');
    END;

    /* 5. CHECK: an order cannot be delivered before it was purchased */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (5, 'Delivery cannot precede purchase', @msg, 'PASS');
        END;
        UPDATE orders SET delivered_ts = purchase_ts - INTERVAL 1 DAY WHERE order_id = v_order;
        INSERT INTO constraint_tests VALUES (5, 'Delivery cannot precede purchase', 'row was updated', 'FAIL');
    END;

    /* 6. CHECK: an order line needs a quantity of at least 1 */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (6, 'Order line quantity must be 1 or more', @msg, 'PASS');
        END;
        UPDATE order_lines SET quantity = 0 WHERE order_id = v_order;
        INSERT INTO constraint_tests VALUES (6, 'Order line quantity must be 1 or more', 'row was updated', 'FAIL');
    END;

    /* 7. PRIMARY KEY: the same product cannot appear twice in one shipment */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (7, 'No duplicate product within a shipment', @msg, 'PASS');
        END;
        INSERT INTO order_lines (order_id, seller_id, product_id, quantity, unit_price, unit_freight)
        SELECT order_id, seller_id, product_id, 1, 10.00, 1.00
        FROM order_lines ORDER BY order_id LIMIT 1;
        INSERT INTO constraint_tests VALUES (7, 'No duplicate product within a shipment', 'row was accepted', 'FAIL');
    END;

    /* 8. CHECK: a zip prefix must be exactly five digits */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO constraint_tests VALUES (8, 'Zip prefix must be five digits', @msg, 'PASS');
        END;
        INSERT INTO zip_prefixes (zip_code_prefix, state_code) VALUES ('1234A', 'SP');
        INSERT INTO constraint_tests VALUES (8, 'Zip prefix must be five digits', 'row was accepted', 'FAIL');
    END;

    ROLLBACK;

    SELECT test_no, rule_tested, result, mysql_said
    FROM constraint_tests
    ORDER BY test_no;

    DROP TEMPORARY TABLE constraint_tests;
END //
DELIMITER ;

CALL sp_test_constraints();

DROP PROCEDURE sp_test_constraints;
