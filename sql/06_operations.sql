/* =====================================================================
   OMIS 3730 Final Project | Olist Marketplace Database
   Script 06 of 06: Putting the database to work

   Run LAST, after scripts 01, A, 03, 04 and 05.
   The recommendations ask Olist to manage to the delivery promise every
   week. This script builds what that needs inside MySQL itself:

     Part 1  Triggers that enforce the hand-off rule on new data
     Part 2  An audit log of order status changes (table + trigger)
     Part 3  A stored procedure for the weekly delivery report
     Part 4  An index for that report, proven with EXPLAIN
     Part 5  Roles: analysts read the views, operations run the report
     Part 6  Live tests of Parts 1 and 2, rolled back afterwards
     Part 7  The data dictionary, read from the table and column COMMENTs

   Re-running the script is safe: every object is dropped or created
   with IF EXISTS / IF NOT EXISTS, and the tests change no data.
   (DELIMITER is a client command understood by MySQL Workbench and the
   mysql command line; it lets a body contain semicolons.)
   ===================================================================== */

SET NAMES utf8mb4;
USE olist_marketplace;


/* =====================================================================
   PART 1. The hand-off rule, enforced on new data
   A parcel cannot reach the carrier before the customer bought it. This
   is not a CHECK constraint because 166 source orders break it and a
   CHECK would reject the historical data (see script 01). Triggers
   protect the future instead: new orders, and edits that move the
   hand-off time, are refused. The 166 historical rows stay as recorded
   and can still be edited in other ways.
   ===================================================================== */
DROP TRIGGER IF EXISTS trg_orders_handoff_bi;
DROP TRIGGER IF EXISTS trg_orders_handoff_bu;

DELIMITER //
CREATE TRIGGER trg_orders_handoff_bi
BEFORE INSERT ON orders
FOR EACH ROW
BEGIN
    IF NEW.carrier_handoff_ts < NEW.purchase_ts THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Carrier hand-off cannot be earlier than the purchase';
    END IF;
END//

CREATE TRIGGER trg_orders_handoff_bu
BEFORE UPDATE ON orders
FOR EACH ROW
BEGIN
    /* only when the hand-off time itself is being changed */
    IF NOT (NEW.carrier_handoff_ts <=> OLD.carrier_handoff_ts)
       AND NEW.carrier_handoff_ts < NEW.purchase_ts THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Carrier hand-off cannot be earlier than the purchase';
    END IF;
END//
DELIMITER ;


/* =====================================================================
   PART 2. Audit log of order status changes
   Every time an order moves to a new status (for example shipped to
   delivered), a row records the old and new status, when, and by whom.
   No foreign key on purpose: an audit trail must survive even if an
   order is later deleted.
   ===================================================================== */
CREATE TABLE IF NOT EXISTS order_status_log (
    log_id      BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT 'Surrogate key, one per status change',
    order_id    CHAR(32)         NOT NULL COMMENT 'The order whose status changed',
    old_status  VARCHAR(12)      NOT NULL COMMENT 'Status before the change',
    new_status  VARCHAR(12)      NOT NULL COMMENT 'Status after the change',
    changed_at  DATETIME         NOT NULL COMMENT 'When the change was made',
    changed_by  VARCHAR(288)     NOT NULL COMMENT 'MySQL account that made the change',
    CONSTRAINT pk_order_status_log PRIMARY KEY (log_id),
    INDEX idx_order_status_log_order (order_id)
) COMMENT = 'Audit log of order status changes, written by trg_orders_status_log';

DROP TRIGGER IF EXISTS trg_orders_status_log;

DELIMITER //
CREATE TRIGGER trg_orders_status_log
AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
    IF NOT (NEW.order_status <=> OLD.order_status) THEN
        INSERT INTO order_status_log (order_id, old_status, new_status, changed_at, changed_by)
        VALUES (NEW.order_id, OLD.order_status, NEW.order_status, NOW(), USER());
    END IF;
END//
DELIMITER ;


/* =====================================================================
   PART 3. The weekly delivery report
   One call returns the three things the recommendations track:
     1. the headline KPI: share of orders delivered by the promised date
     2. the late rate by region, worst first
     3. the seller watch list: sellers who missed 20% or more of their
        shipping limits in the period (at least p_min_shipments)
   The window covers orders DELIVERED between p_from and p_to, inclusive.
   ===================================================================== */
DROP PROCEDURE IF EXISTS sp_delivery_report;

DELIMITER //
CREATE PROCEDURE sp_delivery_report(IN p_from DATE, IN p_to DATE, IN p_min_shipments INT)
    COMMENT 'Delivery-promise report: on-time rate, late rate by region, seller watch list'
BEGIN
    /* 1. Headline KPI */
    SELECT p_from                                                           AS period_start,
           p_to                                                             AS period_end,
           COUNT(*)                                                         AS delivered_orders,
           ROUND(100 * AVG(DATE(o.delivered_ts) <= o.estimated_delivery_date), 1) AS on_time_pct
    FROM orders o
    WHERE o.order_status = 'delivered'
      AND o.delivered_ts >= p_from
      AND o.delivered_ts <  p_to + INTERVAL 1 DAY;

    /* 2. Late rate by customer region */
    SELECT st.region                                                        AS customer_region,
           COUNT(*)                                                         AS delivered_orders,
           ROUND(100 * AVG(DATE(o.delivered_ts) > o.estimated_delivery_date), 1)  AS late_pct
    FROM orders o
    JOIN zip_prefixes z ON z.zip_code_prefix = o.delivery_zip_code_prefix
    JOIN states st      ON st.state_code     = z.state_code
    WHERE o.order_status = 'delivered'
      AND o.delivered_ts >= p_from
      AND o.delivered_ts <  p_to + INTERVAL 1 DAY
    GROUP BY st.region
    ORDER BY late_pct DESC;

    /* 3. Seller watch list */
    SELECT CONCAT(LEFT(sh.seller_id, 8), '...')                             AS seller,
           MAX(sz.state_code)                                               AS seller_state,
           COUNT(*)                                                         AS shipments,
           ROUND(100 * AVG(o.carrier_handoff_ts > sh.shipping_limit_ts), 1) AS missed_handoff_pct,
           ROUND(100 * AVG(DATE(o.delivered_ts) > o.estimated_delivery_date), 1)  AS late_pct
    FROM shipments sh
    JOIN orders o        ON o.order_id         = sh.order_id
    JOIN sellers se      ON se.seller_id       = sh.seller_id
    JOIN zip_prefixes sz ON sz.zip_code_prefix = se.zip_code_prefix
    WHERE o.order_status = 'delivered'
      AND o.delivered_ts >= p_from
      AND o.delivered_ts <  p_to + INTERVAL 1 DAY
      AND o.carrier_handoff_ts >= o.purchase_ts
    GROUP BY sh.seller_id
    HAVING COUNT(*) >= p_min_shipments
       AND AVG(o.carrier_handoff_ts > sh.shipping_limit_ts) >= 0.20
    ORDER BY missed_handoff_pct DESC, shipments DESC
    LIMIT 10;
END//
DELIMITER ;

/* Example: the March 2018 peak, sellers with 10 or more shipments. */
CALL sp_delivery_report('2018-03-01', '2018-03-31', 10);


/* =====================================================================
   PART 4. An index for the report, proven with EXPLAIN
   The report filters orders by delivery date. Without an index MySQL
   reads every order (type ALL, about 99,000 rows); with one it reads
   only the week asked for (type range, 1,567 rows). The rows column is
   the optimizer's estimate, so the full-scan figure can differ slightly
   from run to run. The index is dropped first so
   the before-and-after comparison works every time the script runs
   (MySQL 8.0 has no DROP INDEX IF EXISTS, hence the prepared statement).
   ===================================================================== */
SET @drop_idx = (SELECT IF(COUNT(*) > 0,
                           'ALTER TABLE orders DROP INDEX idx_orders_delivered_ts',
                           'DO 0')
                 FROM information_schema.statistics
                 WHERE table_schema = DATABASE()
                   AND table_name   = 'orders'
                   AND index_name   = 'idx_orders_delivered_ts');
PREPARE stmt FROM @drop_idx;
EXECUTE stmt;
DEALLOCATE PREPARE stmt;

SELECT 'Before the index' AS step;
EXPLAIN
SELECT COUNT(*) AS delivered_orders,
       SUM(DATE(delivered_ts) > estimated_delivery_date) AS late_orders
FROM orders
WHERE delivered_ts >= '2018-03-05'
  AND delivered_ts <  '2018-03-12';

CREATE INDEX idx_orders_delivered_ts ON orders (delivered_ts);

SELECT 'After the index' AS step;
EXPLAIN
SELECT COUNT(*) AS delivered_orders,
       SUM(DATE(delivered_ts) > estimated_delivery_date) AS late_orders
FROM orders
WHERE delivered_ts >= '2018-03-05'
  AND delivered_ts <  '2018-03-12';


/* =====================================================================
   PART 5. Roles and least privilege
   Analysts may read the three analysis views and nothing else.
   Operations may run the weekly report and read the audit log. Both
   views and the procedure run with their definer's rights, so neither
   role needs access to the base tables. People get a role with
       GRANT 'olist_analyst' TO 'name'@'host';
   (no user accounts or passwords are created in this script).
   ===================================================================== */
CREATE ROLE IF NOT EXISTS 'olist_analyst', 'olist_operations';

GRANT SELECT ON olist_marketplace.v_order_review   TO 'olist_analyst';
GRANT SELECT ON olist_marketplace.v_order_facts    TO 'olist_analyst';
GRANT SELECT ON olist_marketplace.v_shipment_facts TO 'olist_analyst';

GRANT EXECUTE ON PROCEDURE olist_marketplace.sp_delivery_report TO 'olist_operations';
GRANT SELECT  ON olist_marketplace.order_status_log             TO 'olist_operations';

SHOW GRANTS FOR 'olist_analyst';
SHOW GRANTS FOR 'olist_operations';


/* =====================================================================
   PART 6. Live tests of the triggers and the audit log
   Same method as script 03: each test runs inside one transaction that
   is rolled back at the end, and the results are kept in a MEMORY
   table, which ignores the rollback.
   ===================================================================== */
DROP PROCEDURE IF EXISTS sp_test_operations;

DELIMITER //
CREATE PROCEDURE sp_test_operations()
BEGIN
    DECLARE v_order      CHAR(32);
    DECLARE v_customer   CHAR(32);
    DECLARE v_zip        CHAR(5);
    DECLARE v_legacy     CHAR(32);
    DECLARE v_old_status VARCHAR(12);
    DECLARE v_logged     INT;

    DROP TEMPORARY TABLE IF EXISTS operations_tests;
    CREATE TEMPORARY TABLE operations_tests (
        test_no      INT,
        rule_tested  VARCHAR(80),
        mysql_said   VARCHAR(255),
        result       VARCHAR(4)
    ) ENGINE = MEMORY;

    /* Test subjects: the first order with order lines (as in script 03)
       and the first delivered order among the 166 historical orders
       whose hand-off is logged before the purchase. */
    SELECT o.order_id, o.customer_unique_id, o.delivery_zip_code_prefix
      INTO v_order, v_customer, v_zip
    FROM orders o
    WHERE o.order_id = (SELECT MIN(order_id) FROM order_lines);

    SELECT MIN(order_id) INTO v_legacy
    FROM orders
    WHERE carrier_handoff_ts < purchase_ts
      AND order_status = 'delivered';

    SELECT order_status INTO v_old_status
    FROM orders
    WHERE order_id = v_legacy;

    START TRANSACTION;

    /* 1. A new order whose hand-off is before its purchase is refused */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO operations_tests VALUES (1, 'New order with hand-off before purchase', @msg, 'PASS');
        END;
        INSERT INTO orders (order_id, customer_unique_id, delivery_zip_code_prefix, delivery_city,
                            order_status, purchase_ts, carrier_handoff_ts, estimated_delivery_date)
        VALUES ('test0000000000000000000000000061', v_customer, v_zip, 'test city',
                'shipped', NOW(), NOW() - INTERVAL 1 DAY, CURDATE() + INTERVAL 20 DAY);
        INSERT INTO operations_tests VALUES (1, 'New order with hand-off before purchase', 'row was accepted', 'FAIL');
    END;

    /* 2. Moving an existing hand-off before the purchase is refused */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO operations_tests VALUES (2, 'Edit that moves hand-off before purchase', @msg, 'PASS');
        END;
        UPDATE orders SET carrier_handoff_ts = purchase_ts - INTERVAL 1 HOUR WHERE order_id = v_order;
        INSERT INTO operations_tests VALUES (2, 'Edit that moves hand-off before purchase', 'row was updated', 'FAIL');
    END;

    /* 3. A historical order can still be edited in other ways */
    BEGIN
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 @msg = MESSAGE_TEXT;
            INSERT INTO operations_tests VALUES (3, 'Historical order: other edits still allowed', @msg, 'FAIL');
        END;
        UPDATE orders SET order_status = 'shipped' WHERE order_id = v_legacy;
        INSERT INTO operations_tests VALUES (3, 'Historical order: other edits still allowed', 'status updated', 'PASS');
    END;

    /* 4. That status change was written to the audit log */
    SELECT COUNT(*) INTO v_logged
    FROM order_status_log
    WHERE order_id = v_legacy AND old_status = v_old_status AND new_status = 'shipped';
    INSERT INTO operations_tests
    VALUES (4, 'Status change is written to the audit log',
            CONCAT(v_logged, ' log row: ', v_old_status, ' to shipped'),
            IF(v_logged = 1, 'PASS', 'FAIL'));

    /* 5. An edit that leaves the status alone writes no log row */
    UPDATE orders SET delivery_city = 'test city' WHERE order_id = v_order;
    SELECT COUNT(*) INTO v_logged
    FROM order_status_log
    WHERE order_id = v_order;
    INSERT INTO operations_tests
    VALUES (5, 'Edit without a status change is not logged',
            CONCAT(v_logged, ' log rows'),
            IF(v_logged = 0, 'PASS', 'FAIL'));

    ROLLBACK;

    SELECT test_no, rule_tested, mysql_said, result
    FROM operations_tests
    ORDER BY test_no;
END//
DELIMITER ;

CALL sp_test_operations();

/* Nothing was kept: the audit log is still empty and the test order does not exist. */
SELECT (SELECT COUNT(*) FROM order_status_log)                                          AS audit_rows_after_tests,
       (SELECT COUNT(*) FROM orders WHERE order_id = 'test0000000000000000000000000061') AS test_orders_left;


/* =====================================================================
   PART 7. The data dictionary
   Every table and column in script 01 carries a COMMENT, so the
   dictionary lives in the database and is read back from
   INFORMATION_SCHEMA instead of being kept in a separate document.
   ===================================================================== */
SELECT t.table_name    AS table_name,
       t.table_comment AS what_it_holds
FROM information_schema.tables t
WHERE t.table_schema = 'olist_marketplace'
  AND t.table_type   = 'BASE TABLE'
ORDER BY FIELD(t.table_name, 'states', 'zip_prefixes', 'customers', 'sellers', 'categories',
               'products', 'orders', 'shipments', 'order_lines', 'payments', 'reviews',
               'order_reviews', 'order_status_log');

SELECT c.table_name                                   AS table_name,
       c.column_name                                  AS column_name,
       c.column_type                                  AS data_type,
       IF(c.is_nullable = 'YES', 'yes', 'no')         AS nullable,
       CONCAT_WS(', ',
                 IF(c.column_key = 'PRI', 'PK', NULL),
                 (SELECT GROUP_CONCAT(CONCAT('FK to ', k.referenced_table_name) SEPARATOR ', ')
                  FROM information_schema.key_column_usage k
                  WHERE k.table_schema = c.table_schema
                    AND k.table_name   = c.table_name
                    AND k.column_name  = c.column_name
                    AND k.referenced_table_name IS NOT NULL)) AS key_role,
       c.column_comment                               AS description
FROM information_schema.columns c
JOIN information_schema.tables t
  ON t.table_schema = c.table_schema AND t.table_name = c.table_name
WHERE c.table_schema = 'olist_marketplace'
  AND t.table_type   = 'BASE TABLE'
ORDER BY FIELD(c.table_name, 'states', 'zip_prefixes', 'customers', 'sellers', 'categories',
               'products', 'orders', 'shipments', 'order_lines', 'payments', 'reviews',
               'order_reviews', 'order_status_log'),
         c.ordinal_position;

/* Done. Objects added by this script: */
SELECT 'trigger'   AS object_type, trigger_name AS object_name
FROM information_schema.triggers
WHERE trigger_schema = 'olist_marketplace'
UNION ALL
SELECT LOWER(routine_type), routine_name
FROM information_schema.routines
WHERE routine_schema = 'olist_marketplace'
UNION ALL
SELECT 'index', CONCAT(table_name, '.', index_name)
FROM information_schema.statistics
WHERE table_schema = 'olist_marketplace'
  AND index_name IN ('idx_orders_delivered_ts', 'idx_order_status_log_order')
  AND seq_in_index = 1;
