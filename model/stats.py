"""Small statistics helpers for the funnel diagnosis and experiment design."""

from __future__ import annotations

import math
from dataclasses import dataclass

from scipy.stats import norm


def two_sided_p(z: float) -> float:
    """Two-sided p-value for a standard-normal test statistic."""
    if z is None or math.isnan(z):
        return float("nan")
    return float(2 * norm.sf(abs(z)))


@dataclass(frozen=True)
class ExperimentDesign:
    baseline_rate: float
    weekly_volume: float
    weeks: int
    alpha: float
    power: float
    n_per_arm: float
    mde_abs: float

    @property
    def mde_rel(self) -> float:
        return self.mde_abs / self.baseline_rate


def mde_two_proportions(baseline_rate: float, n_per_arm: float, alpha: float = 0.05, power: float = 0.80) -> float:
    """Minimum detectable absolute lift for a two-arm test of proportions
    (normal approximation, equal arms, variance at the baseline rate)."""
    z_a = norm.ppf(1 - alpha / 2)
    z_b = norm.ppf(power)
    return float((z_a + z_b) * math.sqrt(2 * baseline_rate * (1 - baseline_rate) / n_per_arm))


def design_experiment(
    baseline_rate: float, weekly_volume: float, weeks: int = 4, alpha: float = 0.05, power: float = 0.80
) -> ExperimentDesign:
    """A/B design: split weekly traffic 50/50 for ``weeks`` weeks."""
    n_per_arm = weekly_volume * weeks / 2
    return ExperimentDesign(
        baseline_rate=baseline_rate,
        weekly_volume=weekly_volume,
        weeks=weeks,
        alpha=alpha,
        power=power,
        n_per_arm=n_per_arm,
        mde_abs=mde_two_proportions(baseline_rate, n_per_arm, alpha, power),
    )


def weeks_to_detect(
    baseline_rate: float, lift_abs: float, weekly_volume: float, alpha: float = 0.05, power: float = 0.80
) -> int:
    """Weeks of 50/50 traffic needed to detect an absolute lift."""
    z = norm.ppf(1 - alpha / 2) + norm.ppf(power)
    n_per_arm = 2 * baseline_rate * (1 - baseline_rate) * (z / lift_abs) ** 2
    return int(math.ceil(2 * n_per_arm / weekly_volume))
