#!/usr/bin/env python3
"""Regenerate the synthetic schedule fixture used by the XCTest target."""
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
fixture = root / "Tests/TinyTVKidsCoreTests/Fixtures/schedule-demo-seed.json"
seed = {
    "rules": {
        "weekday": {"limit": 45, "sleep": "21:00", "wake": "07:00"},
        "weekend": {"limit": 90, "sleep": "22:00", "wake": "08:00"},
    },
    "cases": [
        ("Tue 16:30 open", 2026, 12, 15, 16, 30, 20, "", "weekday", ""),
        ("Tue 17:10 limit warning", 2026, 12, 15, 17, 10, 42, "", "weekday", "Ще 3 хв на сьогодні"),
        ("Tue 17:15 daily limit", 2026, 12, 15, 17, 15, 45, "limit", "weekday", ""),
        ("Tue 20:52 bedtime warning", 2026, 12, 15, 20, 52, 15, "", "weekday", "Скоро час спати: о 21:00"),
        ("Tue 21:05 bedtime lock", 2026, 12, 15, 21, 5, 15, "sleep", "weekday", ""),
        ("Fri 21:15 weekend rollover", 2026, 12, 18, 21, 15, 30, "", "weekday", ""),
        ("Sat 07:30 morning lock", 2026, 12, 19, 7, 30, 0, "sleep", "weekend", ""),
        ("Sat 10:00 open", 2026, 12, 19, 10, 0, 30, "", "weekend", ""),
    ],
}
keys = ("name", "year", "month", "day", "hour", "minute", "used", "locked", "kind", "warn")
seed["cases"] = [dict(zip(keys, row)) for row in seed["cases"]]
fixture.write_text(json.dumps(seed, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
