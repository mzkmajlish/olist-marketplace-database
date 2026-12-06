/* =====================================================================
   OMIS 3730 Final Project | Olist Marketplace Database
   Script 05 of 06: Business questions answered with SQL

   Run AFTER scripts 01, A (the data load) and 04 (the views).
   Each block follows the course framework:
       Business problem > Right question > SQL analysis > Insight > Action
   The insight and action for each question are written up in the report;
   the comment above each query states the question and the technique.

   Management problem
     Olist's sales grew quickly in 2017 but flattened in 2018. Reviews are
     the main public signal of quality on the marketplaces where Olist's
     merchants sell, and only about 3% of customers ever order again.
     Where should Olist act first to raise customer satisfaction and
     repeat purchases while protecting growth?

   Time window: sales trends use January 2017 to August 2018, the 20
   complete months (2016 and September/October 2018 hold only 349 of
   99,441 orders because the dataset starts and ends mid-stream).
   ===================================================================== */

SET NAMES utf8mb4;
USE olist_marketplace;


/* =====================================================================
   A. GROWTH AND SALES MIX
   ===================================================================== */

/* BQ1a. How have orders, sales and average order value moved month by
         month, and where is growth slowing?
   Technique: GROUP BY on a derived month, aggregate functions, and the
   LAG() window function to compare each month with the one before.     */
SELECT purchase_month,
       COUNT(*)                                   AS orders,
       ROUND(SUM(items_value), 0)                 AS sales_gmv_brl,
       ROUND(SUM(items_value) / COUNT(*), 2)      AS avg_order_value_brl,
       ROUND(100 * (SUM(items_value)
             / LAG(SUM(items_value)) OVER (ORDER BY purchase_month) - 1), 1)
                                                  AS gmv_change_vs_prior_month_pct
FROM v_order_facts
WHERE is_valid_sale = 1
  AND items_value IS NOT NULL
  AND purchase_ts >= '2017-01-01'
  AND purchase_ts <  '2018-09-01'
GROUP BY purchase_month
ORDER BY purchase_month;

/* BQ1b. Same eight months, year over year (January to August).
   Technique: conditional aggregation with CASE inside SUM().           */
SELECT ROUND(SUM(CASE WHEN YEAR(purchase_ts) = 2017 THEN items_value END), 0) AS gmv_jan_aug_2017,
       ROUND(SUM(CASE WHEN YEAR(purchase_ts) = 2018 THEN items_value END), 0) AS gmv_jan_aug_2018,
       ROUND(100 * (SUM(CASE WHEN YEAR(purchase_ts) = 2018 THEN items_value END)
                  / SUM(CASE WHEN YEAR(purchase_ts) = 2017 THEN items_value END) - 1), 1)
                                                                            AS yoy_growth_pct,
       SUM(YEAR(purchase_ts) = 2017)                                        AS orders_2017,
       SUM(YEAR(purchase_ts) = 2018)                                        AS orders_2018
FROM v_order_facts
WHERE is_valid_sale = 1
  AND items_value IS NOT NULL
  AND MONTH(purchase_ts) BETWEEN 1 AND 8
  AND YEAR(purchase_ts) IN (2017, 2018);


/* BQ2. Which product categories drive sales, and how satisfied are the
        customers who buy them?
   Technique: two derived tables (sales side and satisfaction side) joined
   on category; LEFT JOIN keeps products with no category; a scalar
   subquery supplies the grand total for the share column.              */
SELECT sales.category,
       sales.orders,
       sales.sales_gmv_brl,
       sales.gmv_share_pct,
       sales.freight_pct_of_price,
       sat.avg_review,
       sat.pct_1_or_2_stars,
       sat.late_pct
FROM (
        SELECT COALESCE(c.category_name_english, '(no category)') AS category,
               COUNT(DISTINCT ol.order_id)                        AS orders,
               ROUND(SUM(ol.quantity * ol.unit_price), 0)         AS sales_gmv_brl,
               ROUND(100 * SUM(ol.quantity * ol.unit_price)
                     / (SELECT SUM(items_value) FROM v_order_facts WHERE is_valid_sale = 1), 1)
                                                                  AS gmv_share_pct,
               ROUND(100 * SUM(ol.quantity * ol.unit_freight)
                     / SUM(ol.quantity * ol.unit_price), 1)       AS freight_pct_of_price
        FROM order_lines ol
        JOIN orders o          ON o.order_id      = ol.order_id
        JOIN products p        ON p.product_id    = ol.product_id
        LEFT JOIN categories c ON c.category_name = p.category_name
        WHERE o.order_status NOT IN ('canceled', 'unavailable')
        GROUP BY category
     ) AS sales
LEFT JOIN (
        SELECT oc.category,
               ROUND(AVG(f.review_score), 2)            AS avg_review,
               ROUND(100 * AVG(f.review_score <= 2), 1) AS pct_1_or_2_stars,
               ROUND(100 * AVG(f.is_late), 1)           AS late_pct
        FROM (
                SELECT DISTINCT ol.order_id,
                       COALESCE(c.category_name_english, '(no category)') AS category
                FROM order_lines ol
                JOIN products p        ON p.product_id    = ol.product_id
                LEFT JOIN categories c ON c.category_name = p.category_name
             ) AS oc
        JOIN v_order_facts f ON f.order_id = oc.order_id
        WHERE f.is_delivered = 1
        GROUP BY oc.category
     ) AS sat ON sat.category = sales.category
ORDER BY sales.sales_gmv_brl DESC
LIMIT 15;


/* =====================================================================
   B. DELIVERY PROMISE AND CUSTOMER SATISFACTION
   ===================================================================== */

/* BQ3. How often does Olist break its delivery promise, and what does a
        broken promise do to the review score?
   Technique: CASE to label groups, AVG over a boolean to get a percent,
   SUM(COUNT(*)) OVER () for each group's share of the total.           */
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


/* BQ4. How much lateness will customers tolerate? Review score by how
        early or late the parcel arrived against the promised date.
   Technique: CASE buckets on DATEDIFF, GROUP BY the bucket alias.      */
SELECT CASE WHEN days_vs_promise <= -10 THEN '1. 10+ days early'
            WHEN days_vs_promise <=   0 THEN '2. 0 to 9 days early'
            WHEN days_vs_promise <=   3 THEN '3. 1 to 3 days late'
            WHEN days_vs_promise <=   7 THEN '4. 4 to 7 days late'
            WHEN days_vs_promise <=  14 THEN '5. 8 to 14 days late'
            ELSE                             '6. 15+ days late' END AS arrival_vs_promise,
       COUNT(*)                                 AS reviewed_orders,
       ROUND(AVG(review_score), 2)              AS avg_review,
       ROUND(100 * AVG(review_score <= 2), 1)   AS pct_1_or_2_stars
FROM v_order_facts
WHERE is_delivered = 1
  AND review_score IS NOT NULL
GROUP BY arrival_vs_promise
ORDER BY arrival_vs_promise;


/* BQ5a. Where are deliveries slowest and most often late? By region.
   Technique: join through zip_prefixes to states (inside the view) and
   aggregate; freight burden = freight as a % of the goods' price.       */
SELECT customer_region,
       COUNT(*)                                         AS delivered_orders,
       SUM(is_late)                                     AS late_orders,
       ROUND(100 * AVG(is_late), 1)                     AS late_pct,
       ROUND(AVG(delivery_days), 1)                     AS avg_delivery_days,
       ROUND(AVG(promised_days), 1)                     AS avg_promised_days,
       ROUND(100 * SUM(freight_value) / SUM(items_value), 1) AS freight_pct_of_price,
       ROUND(AVG(review_score), 2)                      AS avg_review
FROM v_order_facts
WHERE is_delivered = 1
GROUP BY customer_region
ORDER BY late_pct DESC;

/* BQ5b. Which states produce the most late orders?
   Technique: GROUP BY with HAVING to drop states with fewer than 500
   deliveries, a scalar subquery for each state's share of all late
   orders, and a join to states for the full name.                      */
SELECT f.customer_state,
       s.state_name,
       f.customer_region,
       COUNT(*)                          AS delivered_orders,
       SUM(f.is_late)                    AS late_orders,
       ROUND(100 * AVG(f.is_late), 1)    AS late_pct,
       ROUND(100 * SUM(f.is_late)
             / (SELECT SUM(is_late) FROM v_order_facts WHERE is_delivered = 1), 1)
                                         AS share_of_all_late_pct,
       ROUND(AVG(f.delivery_days), 1)    AS avg_delivery_days,
       ROUND(AVG(f.promised_days), 1)    AS avg_promised_days
FROM v_order_facts f
JOIN states s ON s.state_code = f.customer_state
WHERE f.is_delivered = 1
GROUP BY f.customer_state, s.state_name, f.customer_region
HAVING COUNT(*) >= 500
ORDER BY late_orders DESC
LIMIT 10;

/* BQ5c. Late rate for every state, banded for the map in the
         presentation. States with fewer than 300 deliveries are flagged
         instead of banded: a handful of orders moves their rate a lot.
   Technique: GROUP BY with a CASE on aggregates to build the bands.     */
SELECT f.customer_state,
       s.state_name,
       f.customer_region,
       COUNT(*)                          AS delivered_orders,
       SUM(f.is_late)                    AS late_orders,
       ROUND(100 * AVG(f.is_late), 1)    AS late_pct,
       CASE WHEN COUNT(*) < 300           THEN 'too few orders'
            WHEN AVG(f.is_late) >= 0.11   THEN '4. 11% or more'
            WHEN AVG(f.is_late) >= 0.08   THEN '3. 8% to 11%'
            WHEN AVG(f.is_late) >= 0.05   THEN '2. 5% to 8%'
            ELSE                               '1. under 5%' END AS map_band
FROM v_order_facts f
JOIN states s ON s.state_code = f.customer_state
WHERE f.is_delivered = 1
GROUP BY f.customer_state, s.state_name, f.customer_region
ORDER BY late_pct DESC;


/* BQ6. When does the delivery promise break down? Late rate by month.
   Note: orders bought in the last weeks of August 2018 that had not
   arrived when the data was extracted are not counted as delivered, so
   the latest months slightly understate delivery time.
   Technique: GROUP BY month with a date range filter.                  */
SELECT purchase_month,
       COUNT(*)                        AS delivered_orders,
       ROUND(100 * AVG(is_late), 1)    AS late_pct,
       ROUND(AVG(delivery_days), 1)    AS avg_delivery_days,
       ROUND(AVG(promised_days), 1)    AS avg_promised_days,
       ROUND(AVG(review_score), 2)     AS avg_review
FROM v_order_facts
WHERE is_delivered = 1
  AND purchase_ts >= '2017-01-01'
  AND purchase_ts <  '2018-09-01'
GROUP BY purchase_month
ORDER BY purchase_month;


/* =====================================================================
   C. SELLERS
   ===================================================================== */

/* BQ7a. When a seller hands the parcel to the carrier after the shipping
         limit, does the customer get it late and review it worse?
   Technique: the shipments table (one row per order and seller) inside
   v_shipment_facts, CASE labels, a window total for the share column.  */
SELECT CASE missed_handoff WHEN 1 THEN 'Missed shipping limit'
                           ELSE 'Met shipping limit' END     AS seller_handoff,
       COUNT(*)                                             AS shipments,
       ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)     AS pct_of_shipments,
       ROUND(100 * AVG(is_late), 1)                         AS late_delivery_pct,
       ROUND(AVG(review_score), 2)                          AS avg_review,
       ROUND(100 * AVG(review_score <= 2), 1)               AS pct_1_or_2_stars
FROM v_shipment_facts
WHERE is_delivered = 1
  AND missed_handoff IS NOT NULL
GROUP BY missed_handoff
ORDER BY missed_handoff;

/* BQ7b. Where do late orders lose their days: with the seller before the
         hand-off, or with the carrier after it?
   Each delivered order's journey is split into three legs by its time
   stamps: payment approval (purchase to approval), seller preparation
   (approval to carrier hand-off) and carrier transit (hand-off to
   delivery). The 1,388 delivered orders whose time stamps are out of
   order or missing are left out; 95,082 remain.
   Technique: common table expressions (WITH), TIMESTAMPDIFF per leg,
   conditional aggregation for the difference row, UNION ALL.           */
WITH legs AS (
        SELECT f.is_late,
               TIMESTAMPDIFF(HOUR, o.purchase_ts, o.approved_ts)         / 24 AS approval_days,
               TIMESTAMPDIFF(HOUR, o.approved_ts, o.carrier_handoff_ts)  / 24 AS seller_days,
               TIMESTAMPDIFF(HOUR, o.carrier_handoff_ts, o.delivered_ts) / 24 AS carrier_days,
               f.promised_days
        FROM v_order_facts f
        JOIN orders o ON o.order_id = f.order_id
        WHERE f.is_delivered = 1
          AND o.approved_ts        >= o.purchase_ts
          AND o.carrier_handoff_ts >= o.approved_ts
          AND o.delivered_ts       >= o.carrier_handoff_ts
     ),
     by_outcome AS (
        SELECT is_late,
               COUNT(*)           AS orders,
               AVG(approval_days) AS approval_days,
               AVG(seller_days)   AS seller_days,
               AVG(carrier_days)  AS carrier_days,
               AVG(promised_days) AS promised_days
        FROM legs
        GROUP BY is_late
     )
SELECT delivery_outcome, orders, approval_days, seller_days, carrier_days,
       total_days, promised_days
FROM (
        SELECT is_late AS sort_key,
               CASE is_late WHEN 1 THEN 'Late' ELSE 'On time or early' END AS delivery_outcome,
               orders,
               ROUND(approval_days, 1)                               AS approval_days,
               ROUND(seller_days, 1)                                 AS seller_days,
               ROUND(carrier_days, 1)                                AS carrier_days,
               ROUND(approval_days + seller_days + carrier_days, 1)  AS total_days,
               ROUND(promised_days, 1)                               AS promised_days
        FROM by_outcome
        UNION ALL
        SELECT 2,
               'Extra days when late',
               NULL,
               ROUND(MAX(CASE WHEN is_late = 1 THEN approval_days END)
                   - MAX(CASE WHEN is_late = 0 THEN approval_days END), 1),
               ROUND(MAX(CASE WHEN is_late = 1 THEN seller_days END)
                   - MAX(CASE WHEN is_late = 0 THEN seller_days END), 1),
               ROUND(MAX(CASE WHEN is_late = 1 THEN carrier_days END)
                   - MAX(CASE WHEN is_late = 0 THEN carrier_days END), 1),
               ROUND(MAX(CASE WHEN is_late = 1 THEN approval_days + seller_days + carrier_days END)
                   - MAX(CASE WHEN is_late = 0 THEN approval_days + seller_days + carrier_days END), 1),
               ROUND(MAX(CASE WHEN is_late = 1 THEN promised_days END)
                   - MAX(CASE WHEN is_late = 0 THEN promised_days END), 1)
        FROM by_outcome
     ) AS journey
ORDER BY sort_key;


/* BQ8a. How concentrated are sales among sellers?
   Technique: ROW_NUMBER() and COUNT(*) OVER () window functions over a
   derived table of sales per seller.                                   */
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

/* BQ8b. Group established sellers (50+ delivered shipments) by how often
         they miss the shipping limit.
   Technique: aggregate per seller in a derived table, then band the
   sellers with CASE and aggregate again (two-level aggregation).       */
SELECT reliability_band,
       COUNT(*)                                        AS sellers,
       SUM(shipments)                                  AS shipments,
       ROUND(SUM(gmv), 0)                              AS sales_gmv_brl,
       ROUND(100 * SUM(missed) / SUM(shipments), 1)    AS missed_handoff_pct,
       ROUND(100 * SUM(late)   / SUM(shipments), 1)    AS late_delivery_pct,
       ROUND(SUM(review_sum) / SUM(reviewed), 2)       AS avg_review
FROM (
        SELECT seller_id,
               COUNT(*)                          AS shipments,
               SUM(shipment_value)               AS gmv,
               SUM(missed_handoff)               AS missed,
               SUM(is_late)                      AS late,
               SUM(review_score)                 AS review_sum,
               COUNT(review_score)               AS reviewed,
               CASE WHEN AVG(missed_handoff) >= 0.20 THEN '3. Misses 20%+ of limits'
                    WHEN AVG(missed_handoff) >= 0.10 THEN '2. Misses 10-20%'
                    ELSE                                  '1. Misses under 10%' END AS reliability_band
        FROM v_shipment_facts
        WHERE is_delivered = 1
          AND missed_handoff IS NOT NULL
        GROUP BY seller_id
        HAVING COUNT(*) >= 50
     ) AS per_seller
GROUP BY reliability_band
ORDER BY reliability_band;

/* BQ8c. Watch list: the ten largest sellers (by sales) that miss 20% or
         more of their shipping limits.
   Technique: the same per-seller derived table filtered with HAVING,
   joined to states for location, sorted and limited.                   */
SELECT CONCAT(LEFT(ps.seller_id, 8), '...')   AS seller,
       ps.seller_state,
       ps.shipments,
       ROUND(ps.gmv, 0)                       AS sales_gmv_brl,
       ROUND(100 * ps.missed_rate, 1)         AS missed_handoff_pct,
       ROUND(100 * ps.late_rate, 1)           AS late_delivery_pct,
       ROUND(ps.avg_review, 2)                AS avg_review
FROM (
        SELECT seller_id,
               MAX(seller_state)     AS seller_state,
               COUNT(*)              AS shipments,
               SUM(shipment_value)   AS gmv,
               AVG(missed_handoff)   AS missed_rate,
               AVG(is_late)          AS late_rate,
               AVG(review_score)     AS avg_review
        FROM v_shipment_facts
        WHERE is_delivered = 1
          AND missed_handoff IS NOT NULL
        GROUP BY seller_id
        HAVING COUNT(*) >= 50
           AND AVG(missed_handoff) >= 0.20
     ) AS ps
ORDER BY ps.gmv DESC
LIMIT 10;


/* =====================================================================
   D. CUSTOMERS AND PAYMENTS
   ===================================================================== */

/* BQ9a. How many customers come back, and how much of sales do they bring?
   Technique: aggregate orders per customer in a derived table, then
   aggregate again; CASE inside SUM splits repeat and one-time buyers.  */
SELECT COUNT(*)                                                    AS customers,
       SUM(order_count > 1)                                        AS repeat_customers,
       ROUND(100 * AVG(order_count > 1), 2)                        AS repeat_customer_pct,
       ROUND(100 * SUM(CASE WHEN order_count > 1 THEN gmv END) / SUM(gmv), 1)
                                                                   AS repeat_customer_gmv_share_pct,
       MAX(order_count)                                            AS most_orders_by_one_customer
FROM (
        SELECT customer_unique_id,
               COUNT(*)          AS order_count,
               SUM(items_value)  AS gmv
        FROM v_order_facts
        WHERE is_valid_sale = 1
        GROUP BY customer_unique_id
     ) AS per_customer;

/* BQ9b. Does a better first experience make a customer come back?
   Repeat rate by the review score the customer gave their FIRST order.
   Technique: correlated subqueries: one finds each customer's first
   purchase, the other counts that customer's valid orders.             */
SELECT first_order_review,
       COUNT(*)                                AS customers,
       ROUND(100 * AVG(total_orders > 1), 2)   AS pct_who_ordered_again
FROM (
        SELECT f.customer_unique_id,
               ROUND(f.review_score) AS first_order_review,
               (SELECT COUNT(*)
                FROM orders o2
                WHERE o2.customer_unique_id = f.customer_unique_id
                  AND o2.order_status NOT IN ('canceled', 'unavailable')) AS total_orders
        FROM v_order_facts f
        WHERE f.is_delivered = 1
          AND f.review_score IS NOT NULL
          AND f.purchase_ts = (SELECT MIN(o3.purchase_ts)
                               FROM orders o3
                               WHERE o3.customer_unique_id = f.customer_unique_id)
     ) AS first_orders
GROUP BY first_order_review
ORDER BY first_order_review;


/* BQ10a. How do customers pay?
   Technique: GROUP BY on payments with a scalar subquery for the total. */
SELECT payment_type,
       COUNT(DISTINCT order_id)                    AS orders_using_it,
       ROUND(SUM(payment_value), 0)                AS amount_paid_brl,
       ROUND(100 * SUM(payment_value) / (SELECT SUM(payment_value) FROM payments), 1)
                                                   AS share_of_amount_pct,
       ROUND(AVG(installments), 1)                 AS avg_installments
FROM payments
GROUP BY payment_type
ORDER BY amount_paid_brl DESC;

/* BQ10b. Do bigger orders lean on installments? Credit-card orders by
          order value band.
   Technique: join payments to a derived table of order value; CASE bands. */
SELECT CASE WHEN ov.order_value <  50 THEN '1. Under R$50'
            WHEN ov.order_value < 100 THEN '2. R$50 to 99'
            WHEN ov.order_value < 200 THEN '3. R$100 to 199'
            WHEN ov.order_value < 500 THEN '4. R$200 to 499'
            ELSE                           '5. R$500 and up' END AS order_value_band,
       COUNT(*)                                   AS card_orders,
       ROUND(AVG(p.installments), 1)              AS avg_installments,
       ROUND(100 * AVG(p.installments > 1), 1)    AS pct_paying_in_installments
FROM payments p
JOIN (
        SELECT order_id, SUM(quantity * (unit_price + unit_freight)) AS order_value
        FROM order_lines
        GROUP BY order_id
     ) AS ov ON ov.order_id = p.order_id
WHERE p.payment_type = 'credit_card'
  AND p.payment_sequential = 1
GROUP BY order_value_band
ORDER BY order_value_band;


/* =====================================================================
   E. WHAT TO FIX FIRST
   ===================================================================== */

/* BQ11a. What is the rating at stake? Current average review compared with
          two scenarios: late orders halved, and no late orders. Assumes a
          late order, if delivered on time, would be reviewed like the
          average on-time order. Rounding happens only in the outer query.
   Technique: conditional aggregates in a derived table, combined outside. */
SELECT reviewed_orders,
       ROUND(100 * late_share, 1)                                        AS late_share_pct,
       ROUND(avg_all, 2)                                                 AS current_avg_review,
       ROUND(avg_all + 0.5 * late_share * (ontime_avg - late_avg), 2)    AS avg_review_if_late_halved,
       ROUND(ontime_avg, 2)                                              AS avg_review_if_never_late,
       ROUND(100 * low_all, 1)                                           AS current_pct_1_or_2_stars,
       ROUND(100 * (low_all - 0.5 * late_share * (late_low - ontime_low)), 1)
                                                                         AS pct_1_or_2_stars_if_late_halved,
       ROUND(100 * ontime_low, 1)                                        AS pct_1_or_2_stars_if_never_late
FROM (
        SELECT COUNT(*)                                            AS reviewed_orders,
               AVG(is_late)                                        AS late_share,
               AVG(review_score)                                   AS avg_all,
               AVG(CASE WHEN is_late = 0 THEN review_score END)    AS ontime_avg,
               AVG(CASE WHEN is_late = 1 THEN review_score END)    AS late_avg,
               AVG(review_score <= 2)                              AS low_all,
               AVG(CASE WHEN is_late = 0 THEN review_score <= 2 END) AS ontime_low,
               AVG(CASE WHEN is_late = 1 THEN review_score <= 2 END) AS late_low
        FROM v_order_facts
        WHERE is_delivered = 1
          AND review_score IS NOT NULL
     ) AS base;

/* BQ11b. How much of the lateness sits in the two levers this report
          recommends: the worst geographies and missed seller hand-offs?
   Technique: CASE flags summed over the shipment view.                 */
SELECT SUM(is_late)                                                  AS late_shipments,
       ROUND(100 * SUM(is_late AND missed_handoff = 1) / SUM(is_late), 1)
                                                                     AS pct_late_with_missed_handoff,
       ROUND(100 * SUM(is_late AND (customer_state = 'RJ'
             OR customer_state IN (SELECT state_code FROM states WHERE region = 'Northeast')))
             / SUM(is_late), 1)                                      AS pct_late_to_rj_or_northeast,
       ROUND(100 * SUM(is_late AND (missed_handoff = 1 OR customer_state = 'RJ'
             OR customer_state IN (SELECT state_code FROM states WHERE region = 'Northeast')))
             / SUM(is_late), 1)                                      AS pct_late_covered_by_either
FROM v_shipment_facts
WHERE is_delivered = 1
  AND missed_handoff IS NOT NULL;
