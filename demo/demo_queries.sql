-- OMIS 3730 B, Group 2
-- Demo queries for the Olist marketplace database.
-- Open this file in MySQL Workbench, put the cursor inside a statement and press Ctrl+Enter
-- (Cmd+Enter on a Mac) to run just that statement.
-- Queries 1 and 2 are BQ3 and BQ8a from 05_business_questions.sql. Query 3 is the procedure from 06_operations.sql.

USE olist_marketplace;

-- Query 1 (BQ3). What does a late delivery do to the review score?
-- Expect 2 rows. Look at avg_review: 4.29 on time, 2.27 late.
SELECT CASE is_late WHEN 1 THEN 'Late (after promised date)'
                    ELSE 'On time or early' END        AS delivery_outcome,
       COUNT(*)                                        AS delivered_orders,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_delivered,
       ROUND(AVG(delivery_days), 1)                    AS avg_delivery_days,
       ROUND(AVG(promised_days), 1)                    AS avg_promised_days,
       ROUND(AVG(review_score), 2)                     AS avg_review,
       ROUND(100 * AVG(review_score <= 2), 1)          AS pct_1_or_2_stars,
       ROUND(100 * AVG(review_score = 5), 1)           AS pct_5_stars
FROM v_order_facts
WHERE is_delivered = 1
GROUP BY is_late
ORDER BY is_late;

-- Query 2 (BQ8a). How concentrated are sales among sellers?
-- Expect 1 row: 3053 sellers, the top 10% make 67.4% of sales, the top 20% make 82.5%.
SELECT COUNT(*)                                                   AS active_sellers,
       ROUND(100 * SUM(CASE WHEN sales_rank <= 0.10 * seller_total THEN gmv END) / SUM(gmv), 1)
                                                                  AS top_10pct_sellers_gmv_share,
       ROUND(100 * SUM(CASE WHEN sales_rank <= 0.20 * seller_total THEN gmv END) / SUM(gmv), 1)
                                                                  AS top_20pct_sellers_gmv_share
FROM (
        SELECT seller_id,
               gmv,
               ROW_NUMBER() OVER (ORDER BY gmv DESC) AS sales_rank,
               COUNT(*)     OVER ()                  AS seller_total
        FROM (
                SELECT ol.seller_id, SUM(ol.quantity * ol.unit_price) AS gmv
                FROM order_lines ol
                JOIN orders o ON o.order_id = ol.order_id
                WHERE o.order_status NOT IN ('canceled', 'unavailable')
                GROUP BY ol.seller_id
             ) AS seller_sales
     ) AS ranked;

-- Query 3. The weekly delivery report for March 2018, sellers with 10 or more shipments.
-- Expect 3 result tabs: 86.9% on time across 6824 deliveries, the Northeast at 18.1% late, the seller watch list.
CALL sp_delivery_report('2018-03-01', '2018-03-31', 10);
