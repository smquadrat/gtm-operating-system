-- =============================================================================
-- stg_product_events: product telemetry with step number and WoW API growth.
-- =============================================================================

-- name: stg_product_events
CREATE OR REPLACE TEMP VIEW stg_product_events AS
SELECT
    event_id,
    account_id,
    event_ts,
    step_name,
    CAST(LEFT(step_name, 2) AS INTEGER)                                      AS step_number,
    weekly_active_devs,
    api_calls_7d,
    api_calls_prev_7d,
    (api_calls_7d - api_calls_prev_7d) / NULLIF(api_calls_prev_7d, 0)        AS wow_api_growth
FROM product_events;
