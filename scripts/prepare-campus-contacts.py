"""Prepare the offline 办事查 directories from a local HITA Aura source directory.

Source: https://github.com/HIT-A/HITA-Aura/tree/eeb081a1/HITAAura/Resources/CampusContacts
Run from the HITA NEXT root with a temporary Python environment when refreshing data:
    python -m pip install pypinyin==0.55.0
    python scripts/prepare-campus-contacts.py <path-to-CampusContacts>
    node --test scripts/campus-contacts-data.test.cjs
The application and its tests use only the generated UTF-8 resources.
"""

import argparse
import json
from pathlib import Path
import re

from pypinyin import lazy_pinyin


CAMPUSES = ("harbin", "shenzhen", "weihai")
OUTPUT = Path(__file__).resolve().parents[1] / "entry/src/main/resources/rawfile/campus_contacts"


def record(source, strings, lists="", nested=()):
    """Reject unexpected schema changes rather than silently dropping source data."""
    result = {}
    for field in strings.split():
        value = source.get(field)
        if value is not None and not isinstance(value, str):
            raise ValueError(f"Expected string in {field}")
        result[field] = value or ""
    for field in lists.split():
        values = source.get(field)
        if values is None:
            values = []
        if not isinstance(values, list) or any(not isinstance(item, str) for item in values):
            raise ValueError(f"Expected string list in {field}")
        result[field] = values
    if source.keys() - result.keys() - set(nested) - {"symbol", "tint"}:
        raise ValueError("Unrecognized directory field. Check the upstream schema.")
    return result


def index_name(row, key):
    text = row[key]
    # Some short names join several offices with '/'. Search ignores separators.
    syllables = lazy_pinyin(text, errors=lambda s: re.findall("[a-z0-9]", s.lower()))
    # In this directory 单 is a surname. The general dictionary defaults to dān.
    if key == "person" and text.startswith("单"):
        syllables[0] = "shan"
    row["pinyin"] = "".join(syllables)
    row["initials"] = "".join(s[0] for s in syllables)


def hotline(source):
    result = record(source, "id title subtitle phone badge officeLocation sourceURL departmentID",
                    nested=("options",))
    result["options"] = [record(option, "id title subtitle phone externalURL")
                         for option in source.get("options") or []]
    return result


def department(source):
    result = record(source, "id name shortName category summary officeLocation mainPhone email sourceURL accessNote",
                    "keywords", ("entries", "externalAction"))
    index_name(result, "shortName")
    if source.get("externalAction") is not None:
        result["externalAction"] = record(source["externalAction"], "title subtitle url")
    result["entries"] = []
    for item in source.get("entries") or []:
        entry = record(item, "id unit person role duties email officeLocation", "phones keywords")
        index_name(entry, "person")
        result["entries"].append(entry)
    return result


def prepare(folder, campus):
    source = json.loads((folder / f"{campus}-contacts.json").read_text(encoding="utf-8-sig"))
    result = record(source, "campus campusTitle areaCode switchboard address postalCode directoryURL updatedAt",
                    "quickScenarios", ("emergencyHotlines", "departments"))
    result["emergencyHotlines"] = [hotline(h) for h in source.get("emergencyHotlines") or []]
    result["departments"] = [department(d) for d in source.get("departments") or []]
    if result["campus"] != campus or not all(result[key] for key in ("quickScenarios", "emergencyHotlines", "departments")):
        raise ValueError(f"{campus}: missing or mismatched campus data")
    rows = result["departments"] + result["emergencyHotlines"]
    rows.extend(item for d in result["departments"] for item in d["entries"])
    rows.extend(item for h in result["emergencyHotlines"] for item in h["options"])
    ids = {row["id"].strip() for row in rows}
    if "" in ids or len(ids) != len(rows):
        raise ValueError(f"{campus}: missing or duplicate id")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Local folder containing the three *-contacts.json files")
    args = parser.parse_args()
    directories = [prepare(args.source, campus) for campus in CAMPUSES]
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for data in directories:
        payload = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
        (OUTPUT / f"{data['campus']}.json").write_bytes(payload.encode("utf-8"))
        print(f"{data['campus']}: {len(data['departments'])} departments, "
              f"{sum(len(d['entries']) for d in data['departments'])} entries")


if __name__ == "__main__":
    main()
