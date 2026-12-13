"""Runs entered by hand: no file, but they count in the week like any run."""

import os
import tempfile

import pytest

TMP = tempfile.mkdtemp(prefix="marathon-manual-")
os.environ["MARATHON_DATA_DIR"] = TMP
os.environ["MARATHON_DB_PATH"] = os.path.join(TMP, "test.sqlite3")
os.environ["MARATHON_FILES_DIR"] = os.path.join(TMP, "files")
os.environ["MARATHON_STAGING_DIR"] = os.path.join(TMP, "staging")

from fastapi.testclient import TestClient  # noqa: E402

from app import main  # noqa: E402

client = TestClient(main.app)

# Sample plan week 11: Mon 16 Mar 2026; A 8 km (Tue), B 9, C 6, L 16.
WEEK = 11
MONDAY = "2026-03-16"


def session(week: dict, label: str) -> dict:
    return next(s for s in week["sessions"] if s["label"] == label)


def test_manual_run_goes_to_the_session_it_fits_and_counts_in_the_week():
    before = client.get(f"/api/weeks/{WEEK}").json()
    res = client.post(
        "/api/activities/manual",
        json={"date": MONDAY, "distance_km": 7.2, "duration_min": 50, "rpe": 3, "note": "Watch didn't save"},
    )
    assert res.status_code == 200, res.text
    run = res.json()
    assert run["source"] == "manual"
    assert run["week_number"] == WEEK
    assert run["session_label"] == "A"  # Monday, 7.2 km: Tuesday's 8 km A fits best
    assert run["distance_km"] == pytest.approx(7.2)
    assert run["timer_time_s"] == 3000
    assert run["duration_source"] == "manual"
    assert run["has_hr"] is False

    week = client.get(f"/api/weeks/{WEEK}").json()
    a = session(week, "A")
    assert a["status"] == "completed"
    assert a["actual_km"] == pytest.approx(7.2)
    assert a["activity"]["zones"] is None
    assert a["activity"]["hr_drift_pct"] is None
    assert a["activity"]["pace_min_km"] == pytest.approx(50 / 7.2, abs=0.01)
    assert week["actual_km"] == pytest.approx(before["actual_km"] + 7.2)
    monday = next(d for d in week["days"] if d["date"] == MONDAY)
    assert monday["ran_km"] == pytest.approx(7.2)

    detail = client.get(f"/api/activities/{run['id']}").json()
    assert detail["series"] == [] and detail["laps"] == [] and detail["zones"] is None

    block = client.get("/api/block").json()
    assert any(r["id"] == run["id"] for r in block["runs"])

    # recalculating zones leaves it without zones; deleting it removes no file
    assert client.post("/api/zones/recalculate").status_code == 200
    assert client.get(f"/api/activities/{run['id']}").json()["zones"] is None
    assert client.delete(f"/api/activities/{run['id']}?confirm=true").status_code == 200
    assert session(client.get(f"/api/weeks/{WEEK}").json(), "A")["status"] != "completed"


def test_manual_run_to_a_chosen_session_or_as_an_extra():
    week = client.get(f"/api/weeks/{WEEK}").json()
    c = session(week, "C")
    res = client.post("/api/activities/manual",
                      json={"date": MONDAY, "time": "07:30", "distance_km": 5, "week_number": WEEK,
                            "session_id": c["id"]})
    assert res.status_code == 200, res.text
    assert res.json()["session_label"] == "C"
    assert res.json()["auto_assigned"] is False

    taken = client.post("/api/activities/manual",
                        json={"date": MONDAY, "distance_km": 5, "week_number": WEEK, "session_id": c["id"]})
    assert taken.status_code == 409

    extra = client.post("/api/activities/manual",
                        json={"date": MONDAY, "distance_km": 3, "is_extra": True}).json()
    assert extra["is_extra"] is True and extra["extra_type"] == "Extra run"
    # without a duration it adds distance but leaves the week's average pace alone
    pace_before = client.get(f"/api/weeks/{WEEK}").json()["avg_pace_min_km"]
    untimed = client.post("/api/activities/manual", json={"date": MONDAY, "distance_km": 4, "is_extra": True}).json()
    assert untimed["timer_time_s"] is None
    assert client.get(f"/api/weeks/{WEEK}").json()["avg_pace_min_km"] == pace_before
    for rid in (res.json()["id"], extra["id"], untimed["id"]):
        client.delete(f"/api/activities/{rid}?confirm=true")


@pytest.mark.parametrize("body, msg", [
    ({"distance_km": 5}, "date"),
    ({"date": "2999-01-01", "distance_km": 5}, "future"),
    ({"date": "2020-01-01", "distance_km": 5}, "outside"),
    ({"date": MONDAY}, "Distance is required"),
    ({"date": MONDAY, "distance_km": 0}, "above 0"),
    ({"date": MONDAY, "distance_km": "abc"}, "number"),
    ({"date": MONDAY, "distance_km": 5, "duration_min": -3}, "above 0"),
    ({"date": MONDAY, "distance_km": 5, "time": "25:00"}, "HH:MM"),
    ({"date": MONDAY, "distance_km": 5, "rpe": 11}, "Effort"),
])
def test_manual_run_rejects_bad_input(body, msg):
    res = client.post("/api/activities/manual", json=body)
    assert res.status_code == 400
    assert msg in res.json()["detail"]
