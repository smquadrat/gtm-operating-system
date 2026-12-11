-- =============================================================================
-- stg_reps: AE roster with pod key.
-- =============================================================================

-- name: stg_reps
CREATE OR REPLACE TEMP VIEW stg_reps AS
SELECT
    rep_id,
    rep_name,
    segment_focus,
    region,
    segment_focus || ' / ' || region                                         AS pod,
    CAST(quarterly_quota_usd AS DOUBLE)                                      AS quarterly_quota_usd,
    ramp_status,
    tenure_months,
    max_active_opps_capacity
FROM reps;
