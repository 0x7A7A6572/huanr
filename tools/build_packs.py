# -*- coding: utf-8 -*-
"""把英语词表转成换日资料包 JSON。

输入：tools/wordlists/*.txt（mahavivo/english-wordlists）
输出：assets/packs/*.json
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "tools", "wordlists")
OUT = os.path.join(ROOT, "assets", "packs")

# word [phonetic] rest
HEAD = re.compile(r"^([A-Za-z][A-Za-z'.\- ]*?)\s+(?:\[([^\]]*)\]\s*)?(.+)$")
LETTER = re.compile(r"^[A-Za-z]$")
META = re.compile(r"^[（(]共.*词[)）]$")


def parse_lines(path, skip_first_header=False):
    """解析词表，返回 [(word, phonetic, meaning)]。"""
    entries = []
    seen = set()
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = [line.strip() for line in fh]
    started = not skip_first_header
    for line in lines:
        if not line:
            continue
        if not started:
            # 跳过标题行，直到出现字母分组或首个词条
            if LETTER.match(line):
                started = True
            continue
        if META.match(line) or LETTER.match(line):
            continue
        m = HEAD.match(line)
        if not m:
            continue
        word = m.group(1).strip()
        phonetic = (m.group(2) or "").strip()
        meaning = m.group(3).strip()
        # 过滤明显不成立的条目
        if len(word) > 40 or not meaning or word.lower() in seen:
            continue
        if word.lower() == meaning.lower():
            continue
        seen.add(word.lower())
        entries.append((word, phonetic, meaning))
    return entries


def build_pack(pack_id, name, desc, tag, entries, source, license_note):
    cards = []
    for word, phonetic, meaning in entries:
        back = f"[{phonetic}] {meaning}" if phonetic else meaning
        cards.append({
            "type": "flip",
            "front": word,
            "back": back,
            "tag": tag,
        })
    return {
        "id": pack_id,
        "name": name,
        "description": desc,
        "tag": tag,
        "source": source,
        "license": license_note,
        "count": len(cards),
        "cards": cards,
    }


def main():
    os.makedirs(OUT, exist_ok=True)
    packs = []

    cet4 = parse_lines(os.path.join(SRC, "CET4_edited.txt"), skip_first_header=True)
    packs.append(build_pack(
        "cet4", "四级核心词汇", "大学英语四级大纲词汇，适合碎片时间背单词",
        "四级词汇", cet4,
        "mahavivo/english-wordlists (CET4_edited.txt)", "词表公开分享，学习用途",
    ))

    cet6 = parse_lines(os.path.join(SRC, "CET6_edited.txt"))
    packs.append(build_pack(
        "cet6", "六级词汇", "大学英语六级大纲词汇，含音标与中文释义",
        "六级词汇", cet6,
        "mahavivo/english-wordlists (CET6_edited.txt)", "词表公开分享，学习用途",
    ))

    npee = parse_lines(os.path.join(SRC, "NPEE_Wordlist.txt"))
    packs.append(build_pack(
        "npee", "考研英语词汇", "考研英语大纲词汇，含音标与多义项释义",
        "考研词汇", npee,
        "mahavivo/english-wordlists (NPEE_Wordlist.txt)", "词表公开分享，学习用途",
    ))

    for pack in packs:
        path = os.path.join(OUT, pack["id"] + ".json")
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(pack, fh, ensure_ascii=False, separators=(",", ":"))
        print(f"{pack['id']}: {pack['count']} cards -> {os.path.getsize(path) // 1024} KB")


if __name__ == "__main__":
    sys.exit(main())
