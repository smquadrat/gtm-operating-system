"""Shared helpers for running the repository's named-block SQL files.

SQL is layered in the dbt style:

    sql/staging/        stg_*   one view per source table: typing, renames, flags
    sql/intermediate/   int_*   reusable account-grain joins
    sql/0*_*.sql        marts   the three analyses the app and tests read

Each file is split into blocks headed by ``-- name: <block_name>``. Blocks
run in file order on one connection, so temp views created by earlier blocks
are visible to later ones. Blocks that return rows (SELECT / WITH / UNPIVOT)
are collected into a dict of DataFrames. ``run_sql_file`` builds the staging
and intermediate views first, so every mart runs on a fresh connection.
"""

from __future__ import annotations

import re
from pathlib import Path

import duckdb
import pandas as pd

REPO_ROOT = Path(__file__).resolve().parent.parent
SQL_DIR = REPO_ROOT / "sql"
DB_PATH = REPO_ROOT / "data" / "gtm.duckdb"

MODEL_LAYERS: tuple[str, ...] = (
    "staging/stg_snapshot.sql",
    "staging/stg_accounts.sql",
    "staging/stg_product_events.sql",
    "staging/stg_opportunities.sql",
    "staging/stg_reps.sql",
    "intermediate/int_account_funnel.sql",
)

_NAME_RE = re.compile(r"^--\s*name:\s*(\w+)\s*$", re.MULTILINE)
_RESULT_PREFIXES = ("select", "with", "unpivot", "pivot", "from")


def split_named_blocks(sql_text: str) -> list[tuple[str, str]]:
    """Return [(name, statement)] in file order."""
    matches = list(_NAME_RE.finditer(sql_text))
    blocks = []
    for i, m in enumerate(matches):
        end = matches[i + 1].start() if i + 1 < len(matches) else len(sql_text)
        body = sql_text[m.end() : end].strip().rstrip(";").strip()
        blocks.append((m.group(1), body))
    return blocks


def _first_keyword(statement: str) -> str:
    lines = [ln for ln in statement.splitlines() if ln.strip() and not ln.strip().startswith("--")]
    return lines[0].strip().split()[0].lower() if lines else ""


def build_models(con: duckdb.DuckDBPyConnection) -> None:
    """Create (or replace) the staging and intermediate temp views."""
    for rel in MODEL_LAYERS:
        _execute_blocks(con, SQL_DIR / rel)


def run_sql_file(con: duckdb.DuckDBPyConnection, path: str | Path, *, build: bool = True) -> dict[str, pd.DataFrame]:
    """Build the model layers, execute every block in a mart file and return
    result sets by block name."""
    if build:
        build_models(con)
    return _execute_blocks(con, path)


def _execute_blocks(con: duckdb.DuckDBPyConnection, path: str | Path) -> dict[str, pd.DataFrame]:
    path = Path(path)
    if not path.is_absolute():
        path = SQL_DIR / path
    results: dict[str, pd.DataFrame] = {}
    for name, statement in split_named_blocks(path.read_text()):
        if _first_keyword(statement) in _RESULT_PREFIXES:
            results[name] = con.execute(statement).df()
        else:
            con.execute(statement)
    return results


def connect(db_path: str | Path = DB_PATH) -> duckdb.DuckDBPyConnection:
    """Open the warehouse read-only. Temp views live in the connection's memory."""
    return duckdb.connect(str(db_path), read_only=True)
