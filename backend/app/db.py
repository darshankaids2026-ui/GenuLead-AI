"""Database models (SQLAlchemy 2). Works with Supabase Postgres or local SQLite."""
from datetime import datetime, timezone

from sqlalchemy import (
    JSON,
    BigInteger,
    Boolean,
    DateTime,
    Float,
    ForeignKey,
    Index,
    Integer,
    String,
    create_engine,
    inspect,
    text,
)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, sessionmaker

from .config import settings

_connect_args = {"check_same_thread": False} if settings.database_url.startswith("sqlite") else {}
engine = create_engine(settings.database_url, pool_pre_ping=True, connect_args=_connect_args)
SessionLocal = sessionmaker(bind=engine, expire_on_commit=False)


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def as_utc(dt: datetime | None) -> datetime | None:
    """SQLite drops timezone info; treat naive values as UTC."""
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def iso(dt: datetime | None) -> str | None:
    dt = as_utc(dt)
    return dt.isoformat().replace("+00:00", "Z") if dt else None


class Base(DeclarativeBase):
    pass


class Device(Base):
    __tablename__ = "devices"
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    owner_id: Mapped[str] = mapped_column(String(64), index=True)
    name: Mapped[str] = mapped_column(String(80))
    board: Mapped[str] = mapped_column(String(16), default="esp8266")  # "esp32" or "esp8266"
    key_hash: Mapped[str] = mapped_column(String(64), unique=True)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    last_seen_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class Reading(Base):
    __tablename__ = "readings"
    id: Mapped[int] = mapped_column(
        BigInteger().with_variant(Integer, "sqlite"), primary_key=True, autoincrement=True
    )
    device_id: Mapped[str] = mapped_column(ForeignKey("devices.id", ondelete="CASCADE"))
    timestamp: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    heel: Mapped[int] = mapped_column(Integer)
    ball: Mapped[int] = mapped_column(Integer)
    toe: Mapped[int] = mapped_column(Integer)

    # Optional knee-motion values from the two MPU6050s (NULL for insole-only devices).
    # Accel in g, gyro in deg/s, knee angle in degrees from standing.
    thigh_ax: Mapped[float | None] = mapped_column(Float, nullable=True)
    thigh_ay: Mapped[float | None] = mapped_column(Float, nullable=True)
    thigh_az: Mapped[float | None] = mapped_column(Float, nullable=True)
    thigh_gx: Mapped[float | None] = mapped_column(Float, nullable=True)
    thigh_gy: Mapped[float | None] = mapped_column(Float, nullable=True)
    thigh_gz: Mapped[float | None] = mapped_column(Float, nullable=True)
    shank_ax: Mapped[float | None] = mapped_column(Float, nullable=True)
    shank_ay: Mapped[float | None] = mapped_column(Float, nullable=True)
    shank_az: Mapped[float | None] = mapped_column(Float, nullable=True)
    shank_gx: Mapped[float | None] = mapped_column(Float, nullable=True)
    shank_gy: Mapped[float | None] = mapped_column(Float, nullable=True)
    shank_gz: Mapped[float | None] = mapped_column(Float, nullable=True)
    knee_angle: Mapped[float | None] = mapped_column(Float, nullable=True)
    single_mpu: Mapped[bool | None] = mapped_column(Boolean, nullable=True)

    __table_args__ = (Index("ix_readings_device_time", "device_id", "timestamp"),)


MOTION_FIELDS = (
    "thigh_ax", "thigh_ay", "thigh_az", "thigh_gx", "thigh_gy", "thigh_gz",
    "shank_ax", "shank_ay", "shank_az", "shank_gx", "shank_gy", "shank_gz",
    "knee_angle",
)


class WalkSession(Base):
    __tablename__ = "sessions"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    owner_id: Mapped[str] = mapped_column(String(64), index=True)
    device_id: Mapped[str] = mapped_column(ForeignKey("devices.id", ondelete="CASCADE"))
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)


class Report(Base):
    __tablename__ = "reports"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    owner_id: Mapped[str] = mapped_column(String(64), index=True)
    device_id: Mapped[str] = mapped_column(ForeignKey("devices.id", ondelete="CASCADE"))
    period: Mapped[str] = mapped_column(String(8))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), default=utcnow)
    analysis: Mapped[dict] = mapped_column(JSON)


class Profile(Base):
    __tablename__ = "profiles"
    user_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    name: Mapped[str] = mapped_column(String(80), default="")
    daily_goal: Mapped[int] = mapped_column(Integer, default=20)


def init_db() -> None:
    Base.metadata.create_all(engine)
    # Small migration for databases created before the "board" column existed.
    cols = {c["name"] for c in inspect(engine).get_columns("devices")}
    if "board" not in cols:
        with engine.begin() as conn:
            conn.execute(text("ALTER TABLE devices ADD COLUMN board VARCHAR(16) DEFAULT 'esp8266'"))
            conn.execute(text("UPDATE devices SET board = 'esp8266' WHERE board IS NULL"))
    # Migration for databases created before the knee-motion columns existed.
    have = {c["name"] for c in inspect(engine).get_columns("readings")}
    missing = [f for f in MOTION_FIELDS if f not in have]
    if missing or "single_mpu" not in have:
        with engine.begin() as conn:
            for f in missing:
                conn.execute(text(f"ALTER TABLE readings ADD COLUMN {f} REAL"))
            if "single_mpu" not in have:
                conn.execute(text("ALTER TABLE readings ADD COLUMN single_mpu BOOLEAN"))


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
