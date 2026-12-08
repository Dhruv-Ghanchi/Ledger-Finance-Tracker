"""add users.inactivity_warned_at

Revision ID: b7d2e41c9f10
Revises: a1c0f9a8744c
Create Date: 2026-12-09 10:00:00

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "b7d2e41c9f10"
down_revision: Union[str, Sequence[str], None] = "a1c0f9a8744c"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column(
        "users",
        sa.Column("inactivity_warned_at", sa.DateTime(timezone=True), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("users", "inactivity_warned_at")
