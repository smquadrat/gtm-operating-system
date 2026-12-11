-- =============================================================================
-- stg_opportunities: opportunities with stage-group flags and open-opp age.
-- =============================================================================

-- name: stg_opportunities
CREATE OR REPLACE TEMP VIEW stg_opportunities AS
SELECT
    o.opp_id,
    o.account_id,
    o.rep_id,
    o.created_date,
    o.close_date,
    o.stage,
    o.stage IN ('Prospecting', 'Discovery', 'Security_Review')              AS is_open,
    o.stage = 'Closed_Won'                                                   AS is_won,
    o.stage = 'Closed_Lost'                                                  AS is_lost,
    o.close_date >= s.as_of_date - INTERVAL 365 DAY                          AS closed_in_ttm,
    o.close_date >= s.quarter_start                                          AS closed_in_qtd,
    CAST(o.acv_usd AS DOUBLE)                                                AS acv_usd,
    o.sales_cycle_days,
    DATE_DIFF('day', o.created_date, s.as_of_date)                           AS age_days,
    o.segment_at_creation
FROM opportunities AS o
CROSS JOIN stg_snapshot AS s;
