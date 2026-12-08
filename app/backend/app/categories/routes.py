from fastapi import APIRouter, Depends, HTTPException
from typing import Annotated, List, Literal
from pydantic import BaseModel, ConfigDict, StringConstraints
import uuid
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from app.auth.firebase import get_current_user, CurrentUser
from app.subscriptions.checker import require_premium
from app.core.db import db
from app.core.models import CategoryRecord, row_to_dict

router = APIRouter(prefix="/api/categories", tags=["categories"])

class Category(BaseModel):
    model_config = ConfigDict(extra="ignore")
    id: str
    user_id: str
    name: str
    type: str
    is_preset: bool = False

class CategoryCreate(BaseModel):
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=60)]
    type: Literal["income", "expense"]

@router.get("", response_model=List[Category])
async def list_categories(current_user: CurrentUser = Depends(get_current_user)):
    async with db.session() as session:
        records = (
            await session.scalars(
                select(CategoryRecord)
                .where(CategoryRecord.user_id == current_user.firebase_uid)
                .limit(1000)
            )
        ).all()
    return [Category(**row_to_dict(record)) for record in records]

@router.post("", response_model=Category)
async def add_category(
    body: CategoryCreate,
    current_user: CurrentUser = Depends(get_current_user),
    _ = Depends(require_premium)
):
    record = CategoryRecord(
        id=str(uuid.uuid4()),
        user_id=current_user.firebase_uid,
        name=body.name,
        category_type=body.type,
        is_preset=False,
    )
    try:
        async with db.session() as session:
            # "Food" and "food" would show as two near-identical picker options.
            clash = await session.scalar(
                select(CategoryRecord.id).where(
                    CategoryRecord.user_id == current_user.firebase_uid,
                    CategoryRecord.category_type == body.type,
                    func.lower(CategoryRecord.name) == body.name.lower(),
                )
            )
            if clash:
                raise HTTPException(status_code=400, detail="Category already exists")
            session.add(record)
            await session.commit()
    except IntegrityError as exc:
        raise HTTPException(status_code=400, detail="Category already exists") from exc
    return Category(**row_to_dict(record))

@router.delete("/{cat_id}")
async def delete_category(
    cat_id: str,
    current_user: CurrentUser = Depends(get_current_user),
    _ = Depends(require_premium)
):
    async with db.session() as session:
        record = await session.scalar(
            select(CategoryRecord).where(
                CategoryRecord.id == cat_id,
                CategoryRecord.user_id == current_user.firebase_uid,
            )
        )
        if not record:
            raise HTTPException(status_code=404, detail="Not found")
        if record.is_preset:
            raise HTTPException(status_code=400, detail="Cannot delete preset category")
        await session.delete(record)
        await session.commit()
    return {"ok": True}
