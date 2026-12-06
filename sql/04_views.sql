/* =====================================================================
   OMIS 3730 Final Project | Olist Marketplace Database
   Script 04 of 06: Analysis views

   Run AFTER scripts 01 and A (the data load).
   Views save a query under a name so the business questions in script
   05 can reuse the same, consistent definitions (what counts as late,
   what counts as a sale, how an order's review score is measured).

   Shared definitions
     Valid sale    : order_status NOT IN ('canceled', 'unavailable')
     Sales (GMV)   : quantity * unit_price, freight excluded
     Delivered     : order_status = 'delivered' AND delivered_ts IS NOT NULL
     Late          : delivered on a calendar day after the estimated
                     delivery date shown to the customer
     Review score  : average score of the review(s) linked to the order
                     (547 orders have two or more reviews)
   ===================================================================== */

SET NAMES utf8mb4;
USE olist_marketplace;


/* ---------------------------------------------------------------------
   v_order_review: one review score per order.
   --------------------------------------------------------------------- */
CREATE OR REPLACE VIEW v_order_review AS
SELECT orv.order_id,
       AVG(r.review_score) AS review_score,
       COUNT(*)            AS review_count
FROM order_reviews orv
JOIN reviews r ON r.review_id = orv.review_id
GROUP BY orv.order_id;


/* ---------------------------------------------------------------------
   v_order_facts: one row per order with everything the analysis needs.
   Money columns are NULL for the 775 orders that have no order lines
   (mostly 'unavailable' and 'canceled').
   --------------------------------------------------------------------- */
CREATE OR REPLACE VIEW v_order_facts AS
SELECT o.order_id,
       o.customer_unique_id,
       o.order_status,
       CASE WHEN o.order_status IN ('canceled', 'unavailable') THEN 0 ELSE 1 END
                                                   AS is_valid_sale,
       o.purchase_ts,
       DATE_FORMAT(o.purchase_ts, '%Y-%m')         AS purchase_month,
       z.state_code                                AS customer_state,
       st.region                                   AS customer_region,
       ln.items_qty,
       ln.seller_count,
       ln.items_value,
       ln.freight_value,
       ln.items_value + ln.freight_value           AS order_value,
       o.carrier_handoff_ts,
       o.delivered_ts,
       o.estimated_delivery_date,
       CASE WHEN o.order_status = 'delivered' AND o.delivered_ts IS NOT NULL
            THEN 1 ELSE 0 END                      AS is_delivered,
       ROUND(TIMESTAMPDIFF(HOUR, o.purchase_ts, o.delivered_ts) / 24, 1)
                                                   AS delivery_days,
       DATEDIFF(o.estimated_delivery_date, DATE(o.purchase_ts))
                                                   AS promised_days,
       DATEDIFF(DATE(o.delivered_ts), o.estimated_delivery_date)
                                                   AS days_vs_promise,
       CASE WHEN o.delivered_ts IS NULL THEN NULL
            WHEN DATE(o.delivered_ts) > o.estimated_delivery_date THEN 1
            ELSE 0 END                             AS is_late,
       rv.review_score
FROM orders o
JOIN zip_prefixes z  ON z.zip_code_prefix = o.delivery_zip_code_prefix
JOIN states st       ON st.state_code     = z.state_code
LEFT JOIN (
        SELECT order_id,
               SUM(quantity)                AS items_qty,
               COUNT(DISTINCT seller_id)    AS seller_count,
               SUM(quantity * unit_price)   AS items_value,
               SUM(quantity * unit_freight) AS freight_value
        FROM order_lines
        GROUP BY order_id
     ) AS ln ON ln.order_id = o.order_id
LEFT JOIN v_order_review rv ON rv.order_id = o.order_id;


/* ---------------------------------------------------------------------
   v_shipment_facts: one row per (order, seller) shipment, used to judge
   seller reliability. A seller "missed the hand-off" when the parcel
   reached the carrier after the shipping limit. Olist records a single
   hand-off time per order, so the 166 orders whose hand-off is logged
   before the purchase time are excluded as unreliable.
   --------------------------------------------------------------------- */
CREATE OR REPLACE VIEW v_shipment_facts AS
SELECT sh.order_id,
       sh.seller_id,
       sz.state_code                               AS seller_state,
       sh.shipping_limit_ts,
       o.carrier_handoff_ts,
       CASE WHEN o.carrier_handoff_ts IS NULL THEN NULL
            WHEN o.carrier_handoff_ts > sh.shipping_limit_ts THEN 1
            ELSE 0 END                             AS missed_handoff,
       sv.shipment_value,
       f.is_delivered,
       f.is_late,
       f.review_score,
       f.customer_state
FROM shipments sh
JOIN orders o         ON o.order_id         = sh.order_id
JOIN sellers se       ON se.seller_id       = sh.seller_id
JOIN zip_prefixes sz  ON sz.zip_code_prefix = se.zip_code_prefix
JOIN v_order_facts f  ON f.order_id         = sh.order_id
JOIN (
        SELECT order_id, seller_id,
               SUM(quantity * unit_price) AS shipment_value
        FROM order_lines
        GROUP BY order_id, seller_id
     ) AS sv ON sv.order_id = sh.order_id AND sv.seller_id = sh.seller_id
WHERE o.carrier_handoff_ts IS NULL
   OR o.carrier_handoff_ts >= o.purchase_ts;


/* Quick test: each view should return rows. */
SELECT 'v_order_review'   AS view_name, COUNT(*) AS row_count FROM v_order_review
UNION ALL SELECT 'v_order_facts',    COUNT(*) FROM v_order_facts
UNION ALL SELECT 'v_shipment_facts', COUNT(*) FROM v_shipment_facts;
