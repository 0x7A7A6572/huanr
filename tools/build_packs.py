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


HEALTH_TASKS = [
    ("把手机放下一分钟，抬头看远处 20 秒，让眼睛对焦放松", "轻任务", "看远处"),
    ("起身喝几口水，慢慢咽下去，顺便活动一下肩颈", "轻任务", "喝水"),
    ("做一次 20-20-20：看 6 米外 20 秒，再连续眨眼 20 次", "轻任务", "护眼"),
    ("站起来伸直双臂，向上拉伸 15 秒，感受背部打开", "轻任务", "伸展"),
    ("闭上眼睛，深呼吸三次，只注意呼吸的声音", "轻任务", "呼吸"),
    ("用双手搓热掌心，捂住闭上的眼睛 10 秒", "轻任务", "护眼"),
    ("转动脖子顺时针、逆时针各 5 圈，动作要慢", "轻任务", "颈椎"),
    ("起身走动两步，把手机屏幕拿远一点再继续看", "轻任务", "习惯"),
    ("揉一揉太阳穴和眉心，放松面部肌肉 15 秒", "轻任务", "放松"),
    ("把手腕翻转拉伸 10 秒，缓解长时间滑手机的手酸", "轻任务", "手部"),
    ("单脚站立 20 秒，注意保持平衡，活动一下脚踝", "轻任务", "活动"),
    ("看向窗外找三样绿色的东西，让眼睛离开屏幕", "轻任务", "护眼"),
    ("倒一杯水放在手边，提醒自己每小时喝一次", "轻任务", "喝水"),
    ("收一下下巴，把头摆正，检查自己是不是低头太久", "轻任务", "姿势"),
    ("深呼吸后数到 5 再继续刷，给自己一个暂停键", "轻任务", "呼吸"),
    ("整理一下桌面，把杂物推远，给眼睛留出休息区", "轻任务", "环境"),
    ("把亮度调到自己舒服的程度，别在暗处看屏幕", "轻任务", "护眼"),
    ("做十个深蹲或原地踏步 30 秒，让身体热起来", "轻任务", "活动"),
    ("揉搓双手手指关节，每个指头各转两圈", "轻任务", "手部"),
    ("闭眼回想刚才看到的最后一个知识点，再睁开", "轻任务", "记忆"),
]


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

    health = []
    for front, tag, _ in HEALTH_TASKS:
        health.append({"type": "task", "front": front, "back": "", "tag": tag})
    packs.append({
        "id": "health_tasks",
        "name": "玩手机健康提醒",
        "description": "20 条护眼、喝水、伸展、姿势提醒，减少低头玩手机的损耗",
        "tag": "轻任务",
        "source": "换日原创",
        "license": "自建内容",
        "count": len(health),
        "cards": health,
    })

    for pack in packs:
        path = os.path.join(OUT, pack["id"] + ".json")
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            json.dump(pack, fh, ensure_ascii=False, separators=(",", ":"))
        print(f"{pack['id']}: {pack['count']} cards -> {os.path.getsize(path) // 1024} KB")


if __name__ == "__main__":
    sys.exit(main())
