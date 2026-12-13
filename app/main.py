"""expense-api: kleine REST-API zum Erfassen und Auswerten von Ausgaben."""

import os
from contextlib import asynccontextmanager
from datetime import date
from decimal import Decimal
from typing import Annotated

from fastapi import Depends, FastAPI, HTTPException, Query, status
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field
from sqlalchemy import func, select, text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from app.db import Base, Expense, engine, get_session
from app.observability import EXPENSES_CREATED, setup_observability, start_metrics_server

# Wird später von der CI-Pipeline auf den Git-Commit gesetzt. So sieht man im
# Betrieb sofort, welche Version läuft.
APP_VERSION = os.getenv("APP_VERSION", "dev")
# Eigener Port für /metrics, wird nicht veröffentlicht (siehe compose.prod.yaml). 0 = aus.
METRICS_PORT = int(os.getenv("METRICS_PORT", "9100"))

MONTH_PATTERN = r"^\d{4}-(0[1-9]|1[0-2])$"
CENT = Decimal("0.01")


@asynccontextmanager
async def lifespan(_: FastAPI):
    # Für ein Lernprojekt reicht create_all. In echten Projekten: Migrationen (Alembic).
    Base.metadata.create_all(engine)
    metrics_server = start_metrics_server(METRICS_PORT)
    yield
    if metrics_server is not None:
        metrics_server.shutdown()
        metrics_server.server_close()


app = FastAPI(title="expense-api", version=APP_VERSION, lifespan=lifespan)
setup_observability(app, APP_VERSION)
SessionDep = Annotated[Session, Depends(get_session)]


class ExpenseIn(BaseModel):
    amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    category: str = Field(min_length=1, max_length=50)
    description: str = Field(default="", max_length=200)
    spent_on: date


class ExpenseOut(BaseModel):
    id: int
    amount: Decimal
    category: str
    description: str
    spent_on: date


class Summary(BaseModel):
    month: str
    total: Decimal
    by_category: dict[str, Decimal]


def cents_to_decimal(cents: int) -> Decimal:
    return (Decimal(cents) / 100).quantize(CENT)


def to_out(e: Expense) -> ExpenseOut:
    return ExpenseOut(
        id=e.id,
        amount=cents_to_decimal(e.amount_cents),
        category=e.category,
        description=e.description,
        spent_on=e.spent_on,
    )


def month_range(month: str) -> tuple[date, date]:
    year, mon = map(int, month.split("-"))
    start = date(year, mon, 1)
    end = date(year + 1, 1, 1) if mon == 12 else date(year, mon + 1, 1)
    return start, end


@app.get("/health")
def health(session: SessionDep):
    """Für Load Balancer, Deployment-Checks und Monitoring: läuft die App, erreicht sie die DB?"""
    try:
        session.execute(text("SELECT 1"))
    except SQLAlchemyError:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "error", "database": "unreachable", "version": APP_VERSION},
        )
    return {"status": "ok", "database": "ok", "version": APP_VERSION}


@app.post("/expenses", status_code=status.HTTP_201_CREATED, response_model=ExpenseOut)
def create_expense(data: ExpenseIn, session: SessionDep):
    expense = Expense(
        amount_cents=int(data.amount * 100),
        category=data.category.strip().lower(),
        description=data.description.strip(),
        spent_on=data.spent_on,
    )
    session.add(expense)
    session.commit()
    EXPENSES_CREATED.inc()
    return to_out(expense)


@app.get("/expenses", response_model=list[ExpenseOut])
def list_expenses(
    session: SessionDep,
    month: Annotated[str | None, Query(pattern=MONTH_PATTERN)] = None,
):
    stmt = select(Expense).order_by(Expense.spent_on, Expense.id)
    if month:
        start, end = month_range(month)
        stmt = stmt.where(Expense.spent_on >= start, Expense.spent_on < end)
    return [to_out(e) for e in session.scalars(stmt)]


@app.get("/expenses/summary", response_model=Summary)
def summary(session: SessionDep, month: Annotated[str, Query(pattern=MONTH_PATTERN)]):
    start, end = month_range(month)
    rows = session.execute(
        select(Expense.category, func.sum(Expense.amount_cents))
        .where(Expense.spent_on >= start, Expense.spent_on < end)
        .group_by(Expense.category)
        .order_by(Expense.category)
    ).all()
    by_category = {cat: cents_to_decimal(total) for cat, total in rows}
    return Summary(
        month=month,
        total=cents_to_decimal(sum(total for _, total in rows)),
        by_category=by_category,
    )


@app.get("/expenses/{expense_id}", response_model=ExpenseOut)
def get_expense(expense_id: int, session: SessionDep):
    expense = session.get(Expense, expense_id)
    if expense is None:
        raise HTTPException(status_code=404, detail="Expense not found")
    return to_out(expense)
