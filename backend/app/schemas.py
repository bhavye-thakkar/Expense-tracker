from pydantic import BaseModel, EmailStr, Field, constr, confloat
from datetime import datetime
from typing import Literal, Optional


# Common base class for expense schemas
class ExpenseSchemaBase(BaseModel):
    category: constr(min_length=1)
    amount: confloat(ge=0)
    description: Optional[str] = None
    date: datetime


class ExpenseBase(ExpenseSchemaBase):
    payment_method: constr(min_length=1)


class ExpenseCreate(ExpenseBase):
    pass


class Expense(ExpenseBase):
    id: int
    date: datetime
    user_id: int

    class Config:
        orm_mode = True


class UserBase(BaseModel):
    email: EmailStr
    full_name: constr(min_length=1)  # Non-empty string


class UserCreate(UserBase):
    password: constr(min_length=1)  # Non-empty string


class User(UserBase):
    id: int
    expenses: list[Expense] = []

    class Config:
        orm_mode = True


class Token(BaseModel):
    access_token: str
    token_type: str


class TokenData(BaseModel):
    email: Optional[str] = None


class ExpenseSplitBase(BaseModel):
    amount: float
    paid: bool = False


class ExpenseSplitCreate(ExpenseSplitBase):
    user_id: int


class ExpenseSplit(ExpenseSplitBase):
    id: int
    expense_id: int
    user_id: int

    class Config:
        from_attributes = True  # Updated from orm_mode


class GroupExpenseBase(ExpenseSchemaBase):
    split_type: str = "equal"
    custom_splits: Optional[dict[int, float]] = None


class GroupExpenseCreate(GroupExpenseBase):
    pass


class GroupExpense(GroupExpenseBase):
    id: int
    date: datetime
    paid_by: int
    splits: list[ExpenseSplit]
    user_split: Optional[float] = None  # Amount this user owes/is owed
    is_paid_by_user: Optional[bool] = None  # Whether current user paid this expense

    class Config:
        from_attributes = True


class GroupBase(BaseModel):
    name: constr(min_length=1)


class GroupCreate(GroupBase):
    pass


class Group(GroupBase):
    id: int
    created_by: int
    created_at: datetime

    class Config:
        from_attributes = True  # Updated from orm_mode


class GroupMemberBase(BaseModel):
    id: int
    full_name: str
    email: str

    class Config:
        from_attributes = True


class GroupMember(GroupMemberBase):
    joined_at: datetime


class UserProfile(GroupMemberBase):
    pass


class UserUpdate(BaseModel):
    full_name: constr(strip_whitespace=True, min_length=1)


class MemberAdd(BaseModel):
    email: constr(strip_whitespace=True, min_length=1)


class MemberSummary(GroupMemberBase):
    paid: float
    share: float
    balance: float


class ChatMessage(BaseModel):
    role: Literal["user", "model"]
    text: constr(min_length=1, max_length=4000)


class ChatRequest(BaseModel):
    messages: list[ChatMessage] = Field(min_length=1, max_length=50)


class ChatReply(BaseModel):
    reply: str


class CategorizeItem(BaseModel):
    id: str
    text: constr(max_length=1000)


class CategorizeRequest(BaseModel):
    items: list[CategorizeItem] = Field(min_length=1, max_length=100)


class CategoryResult(BaseModel):
    category: str
    confidence: float
    source: Literal["gemini", "rules"]
    item: Optional[str] = None  # Gemini's guess of what was bought ("Padika"); left out when there's none


class CategorizeResponse(BaseModel):
    results: dict[str, CategoryResult]
