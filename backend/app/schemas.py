from pydantic import BaseModel, EmailStr, Field, constr, confloat, field_validator, model_validator
from datetime import datetime
from typing import Annotated, Literal, Optional

from .clock import to_ist


# Common base class for expense schemas
class ExpenseSchemaBase(BaseModel):
    category: constr(min_length=1)
    amount: confloat(ge=0)
    description: Optional[str] = None
    date: datetime

    @field_validator("date")
    @classmethod
    def in_indian_time(cls, d):
        return to_ist(d)


class ExpenseBase(ExpenseSchemaBase):
    payment_method: constr(min_length=1)
    # tags picked by hand; the app adds the user's word-matched tags on top when it shows them
    tags: list[constr(strip_whitespace=True, min_length=1, max_length=30)] = Field(default_factory=list, max_length=10)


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
    # "split": Splitwise-style, expenses are split and members owe each other.
    # "track": everyone's spending is just added up; whoever paid carries it, nobody owes.
    kind: Literal["split", "track"] = "split"  # groups from before this are "split"
    description: Optional[constr(strip_whitespace=True, max_length=300)] = None  # "Flat 4B, rent and bills"


class GroupCreate(GroupBase):
    pass


class GroupUpdate(BaseModel):
    """Rename a group or switch it between splitting and just tracking. Leave a field out to keep it."""
    name: Optional[constr(strip_whitespace=True, min_length=1)] = None
    kind: Optional[Literal["split", "track"]] = None
    description: Optional[constr(strip_whitespace=True, max_length=300)] = None  # "" clears it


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
    code: Optional[str] = None  # 6-digit Spendscape number, shared to be added to groups


# Monthly limit per category, e.g. {"Food": 5000}. A category left out has no budget.
BudgetMap = Annotated[
    dict[constr(strip_whitespace=True, min_length=1, max_length=40), confloat(gt=0, le=1e12)],
    Field(max_length=50),
]


class UserUpdate(BaseModel):
    full_name: constr(strip_whitespace=True, min_length=1)


class MemberAdd(BaseModel):
    """Who to add: their Spendscape number (code) or their email."""
    email: Optional[constr(strip_whitespace=True, min_length=1)] = None
    code: Optional[constr(strip_whitespace=True, pattern=r"^\d{6}$")] = None

    @model_validator(mode="after")
    def one_of(self):
        if not self.email and not self.code:
            raise ValueError("Give their Spendscape number or email")
        return self


class SplitPaid(BaseModel):
    paid: bool


class SettleUp(BaseModel):
    with_user_id: int  # the other person you squared up with


class MemberSummary(GroupMemberBase):
    paid: float
    share: float
    balance: float


class ChatMessage(BaseModel):
    role: Literal["user", "model"]
    text: constr(min_length=1, max_length=4000)


class Attachment(BaseModel):
    """A photo or PDF sent with the last message: a DMart bill, a UPI screenshot, a statement."""
    mime_type: Literal["image/jpeg", "image/png", "image/webp", "image/heic", "image/heif", "application/pdf"]
    data: constr(min_length=1, max_length=14_000_000)  # base64 of a file up to ~10 MB


class ChatRequest(BaseModel):
    messages: list[ChatMessage] = Field(min_length=1, max_length=50)
    attachment: Optional[Attachment] = None


class BillExpense(BaseModel):
    """What an attached bill says was paid, for the app to offer as a new expense."""
    merchant: str
    amount: float
    category: str
    date: Optional[str] = None  # YYYY-MM-DD, when the bill shows one
    payment_method: Optional[str] = None
    payments: Optional[dict[str, float]] = None  # {"Cash": 200, "UPI": 300} when paid more than one way


class FuelPrices(BaseModel):
    city: str
    date: str
    petrol: Optional[float] = None  # rupees per litre
    diesel: Optional[float] = None  # rupees per litre
    cng: Optional[float] = None  # rupees per kg


class ChatReply(BaseModel):
    reply: str
    expense: Optional[BillExpense] = None  # only when the attachment shows money paid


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
