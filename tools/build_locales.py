#!/usr/bin/env python3
"""
Converts scripts/strings_aligned.txt into clean, readable external localization JSON files
for Godot 4.8 (assets/locales/ru.json, en.json, locales_index.json).

Replaces all legacy J2ME control escape sequences (\\x13..\\x1c) with human-readable tags
so zero raw control bytes (0x00..0x1F except \\n) remain.
"""

from __future__ import annotations

import ast
import json
import re
from pathlib import Path
from typing import Dict, List


COLOR_MAP = {
    "2": "white",
    "3": "light",
    "5": "gray",
    "6": "white",
    "7": "white",
    "21": "yellow",
    "23": "orange",
    "24": "cyan",
}

ENTRY_RE = re.compile(r"^\[\s*(\d+)\]\s+RU:\s+(.+)$")
EN_RE = re.compile(r"^\s+EN:\s+(.+)$")


def clean_j2me_markup(text: str) -> str:
    """Replace J2ME byte formatting escapes with readable tags."""
    out: List[str] = []
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        code = ord(ch)
        if code == 0x1B:  # color tag: \x1b<num>: or bare \x1b
            m = re.match(r"(\d+):", text[i + 1 :])
            if m:
                cid = m.group(1)
                cname = COLOR_MAP.get(cid, f"c{cid}")
                out.append(f"[color={cname}]")
                i += 1 + len(m.group(0))
                continue
            m2 = re.match(r"%(\d+)", text[i + 1 :])
            if m2:
                out.append(f"[color=%{m2.group(1)}]")
                i += 1 + len(m2.group(0))
                continue
            out.append("[/color]")
            i += 1
            continue
        if code == 0x13:  # font tag: \x13<num>:
            m = re.match(r"(\d+):", text[i + 1 :])
            if m:
                out.append(f"[font={m.group(1)}]")
                i += 1 + len(m.group(0))
                continue
            i += 1
            continue
        if code == 0x14:
            out.append("[left]")
            i += 1
            continue
        if code == 0x15:
            out.append("[right]")
            i += 1
            continue
        if code == 0x16:
            out.append("[center]")
            i += 1
            continue
        if code == 0x18:
            out.append("[row]")
            i += 1
            continue
        if code == 0x19:  # tab/column: \x19<num|%\d>:
            m = re.match(r"(%\d+|\d+):", text[i + 1 :])
            if m:
                out.append(f"[tab={m.group(1)}]")
                i += 1 + len(m.group(0))
                continue
            i += 1
            continue
        if code == 0x1C:  # vertical spacing: \x1c<num>:
            m = re.match(r"(\d+):", text[i + 1 :])
            if m:
                out.append(f"[space={m.group(1)}]")
                i += 1 + len(m.group(0))
                continue
            i += 1
            continue
        if code < 0x20 and ch != "\n":
            i += 1
            continue
        out.append(ch)
        i += 1

    return "".join(out)


def parse_aligned(path: Path) -> tuple[Dict[str, str], Dict[str, str]]:
    lines = path.read_text(encoding="utf-8").splitlines()
    ru: Dict[str, str] = {}
    en: Dict[str, str] = {}
    cur_idx: str | None = None

    for line in lines:
        m_ru = ENTRY_RE.match(line)
        if m_ru:
            cur_idx = m_ru.group(1)
            val = ast.literal_eval(m_ru.group(2))
            ru[cur_idx] = clean_j2me_markup(val)
            continue
        m_en = EN_RE.match(line)
        if m_en and cur_idx is not None:
            val = ast.literal_eval(m_en.group(1))
            en[cur_idx] = clean_j2me_markup(val)
            cur_idx = None

    return ru, en


def main() -> int:
    repo_root = Path(__file__).resolve().parents[2]
    src = repo_root / "scripts" / "strings_aligned.txt"
    out_dir = repo_root / "godot_playman" / "assets" / "locales"
    out_dir.mkdir(parents=True, exist_ok=True)

    ru, en = parse_aligned(src)
    if len(ru) != 208 or len(en) != 208:
        raise ValueError(f"Expected 208 strings each, got RU={len(ru)}, EN={len(en)}")

    # Rename "Блэйзи" -> "Блейз" in Russian localization
    for key in ("82", "129", "131"):
        if key in ru:
            ru[key] = ru[key].replace("Блэйзи", "Блейз")

    # Fix rival names and grammatical gender in Russian localization
    ru["77"] = "Ниндзя"
    ru["78"] = "Биг Ди"
    ru["108"] = (
        'Госпиталь - территория Трикс. В бегах она ещё не сильна, но по стенам лазает будь здоров. '
        '"Ты можешь никогда не быть уверенным среди бетонных джунглей, но благоразумно выбирай свой путь."'
    )
    ru["111"] = 'Территория Вайпер. Она мастер мелких препятствий. "Самое главное в движении - это стиль!"'
    ru["112"] = (
        'Территория Ниндзя. Это её любимая часть города, с прекрасным пейзажем на Восток, её далёкий дом. '
        '"Я пришла сюда ради пейзажа."'
    )
    ru["114"] = (
        'Крыши Центрального Парка целиком и полностью принадлежат Биг Ди. '
        '"Я слышал ты научился прыгать, но я не видел этого!" Внимание! Биг Ди крут, и он знает об этом.'
    )
    ru["130"] = (
        "Плеймэн - мастер всех возможных видов спорта. "
        "Кроме пляжного волейбола, футбола и атлетики теперь он и спортсмен-экстремал!"
    )
    ru["131"] = "Сестра Плэймена, Блейз, познакомила брата с экстримом. Она всегда готова к действию!"

    # Update Controls (86) and About (137) for Godot 4 cross-platform remaster
    ru["86"] = (
        "[left]Клавиатура[/left][color=orange][font=2]WASD / Стрелки[/color][font=1]\n"
        "[left]Геймпад[/left][color=orange][font=2]Крестовина / Левый стик[/color][font=1]\n"
        "[left]Вверх[/left][color=orange][font=2]прыжок / стена[/color][font=1]\n"
        "[left]Вниз[/left][color=orange][font=2]кувырок / приземление[/color][font=1]\n"
        "[left]Вперёд / Назад[/left][color=orange][font=2]трюки / отскок[/color][font=1]\n"
        "[left]Пауза[/left][color=orange][font=2]Esc / P / Start / ||[/color][font=1]\n"
        "[left]Экран[/left][color=orange][font=2]F11 — полный экран[/color][font=1]\n"
        "[left]Сенсор[/left][color=orange][font=2]Кнопки или Свайпы в Настройках[/color][font=1]"
    )
    en["86"] = (
        "[left]Keyboard[/left][color=orange][font=2]WASD / Arrow keys[/color][font=1]\n"
        "[left]Gamepad[/left][color=orange][font=2]D-Pad / Left Stick[/color][font=1]\n"
        "[left]Up[/left][color=orange][font=2]jump / wall climb[/color][font=1]\n"
        "[left]Down[/left][color=orange][font=2]roll / landing[/color][font=1]\n"
        "[left]Forward / Back[/left][color=orange][font=2]tricks / wall jump[/color][font=1]\n"
        "[left]Pause[/left][color=orange][font=2]Esc / P / Start / ||[/color][font=1]\n"
        "[left]Display[/left][color=orange][font=2]F11 — toggle fullscreen[/color][font=1]\n"
        "[left]Touch[/left][color=orange][font=2]Buttons or Swipes in Options[/color][font=1]"
    )

    ru["137"] = (
        "[color=yellow]Playman Extreme Running Remake (Плэймен Экстремальный Бег) [color=light]\n"
        "Версия 1.0.1\n\n"
        "© 2007 RealNetworks, Inc. Все права защищены.\n"
        "Опубликовано RealNetworks, Inc.\n"
        "Разработано Mr.Goodliving Ltd.\n\n"
        "[color=yellow]Перевод на русский:[/color] Сергеев Максим ака Yoti.\n\n"
        "[color=yellow]Godot 4.8 Remake (v1.0.1):[/color]\n"
        "Кроссплатформенный ремейк (Windows, Android) на базе ресурсов v1.0.4 "
        "с внешними локализациями, 60–240 FPS интерполяцией и осовремененной физикой, "
        "сохраняющей все оригинальные маршруты."
    )
    en["137"] = (
        "[color=yellow]Playman Extreme Running Remake [color=light]\n"
        "Version 1.0.1\n\n"
        "© 2007 RealNetworks, Inc. All rights reserved.\n"
        "Published by RealNetworks, Inc.\n"
        "Developed by Mr.Goodliving Ltd.\n\n"
        "[color=yellow]Godot 4.8 Remake (v1.0.1):[/color]\n"
        "Cross-platform remake (Windows, Android) powered by v1.0.4 assets "
        "with external JSON locales, 60–240 FPS physics interpolation and modernized parkour "
        "physics that strictly preserve all original routes."
    )

    ru_extra = {
        "fps_limit": "Лимит FPS",
        "fps_unlimited": "Без лимита",
        "camera_zoom": "Масштаб камеры",
        "zoom_close": "Крупно",
        "zoom_normal": "Стандарт",
        "zoom_wide": "Широко",
        "time_of_day": "Время суток",
        "tod_auto": "Как в уровне",
        "tod_day": "День",
        "tod_sunset": "Закат",
        "tod_night": "Ночь",
        "touch_mode": "Сенсорное управление",
        "touch_buttons": "Кнопки",
        "touch_left_handed": "Левша",
        "touch_dpad": "D-pad",
        "touch_swipes": "Свайпы",
        "gamepad_vibration": "Вибрация геймпада",
        "ghost_replay": "Призрак лучшего забега",
        "stats_title": "Статистика и рекорды",
        "backup_export": "Экспорт сохранений (JSON)",
        "backup_import": "Импорт сохранений / Android-бэкапа",
        "fullscreen": "Полный экран",
        "volume_music": "Громкость музыки",
        "volume_sfx": "Громкость эффектов",
        "flow_label": "FLOW",
        "unlock_all": "Открыть все районы",
        "tour_hint": "Обзор трассы — Enter / Пробел / клик для старта",
        "show_intro": "Заставка при запуске",
        "to_menu": "В меню",
        "btn_scale": "Размер кнопок",
        "btn_opacity": "Прозрачность кнопок",
    }
    en_extra = {
        "fps_limit": "FPS limit",
        "fps_unlimited": "Unlimited",
        "camera_zoom": "Camera zoom",
        "zoom_close": "Close",
        "zoom_normal": "Normal",
        "zoom_wide": "Wide",
        "time_of_day": "Time of day",
        "tod_auto": "Level default",
        "tod_day": "Day",
        "tod_sunset": "Sunset",
        "tod_night": "Night",
        "touch_mode": "Touch controls",
        "touch_buttons": "Buttons",
        "touch_left_handed": "Left-handed",
        "touch_dpad": "D-pad",
        "touch_swipes": "Swipes",
        "gamepad_vibration": "Gamepad vibration",
        "ghost_replay": "Best-run ghost",
        "stats_title": "Stats & Records",
        "backup_export": "Export saves (JSON)",
        "backup_import": "Import saves / Android backup",
        "fullscreen": "Fullscreen",
        "volume_music": "Music volume",
        "volume_sfx": "SFX volume",
        "flow_label": "FLOW",
        "unlock_all": "Unlock all districts",
        "tour_hint": "Course preview — Enter / Space / click to start",
        "show_intro": "Startup intro",
        "to_menu": "Menu",
        "btn_scale": "Button size",
        "btn_opacity": "Button opacity",
    }

    ru_payload = {
        "code": "ru",
        "name": "Русский",
        "strings": ru,
        "ui_extra": ru_extra,
    }
    en_payload = {
        "code": "en",
        "name": "English",
        "strings": en,
        "ui_extra": en_extra,
    }

    (out_dir / "ru.json").write_text(json.dumps(ru_payload, ensure_ascii=False, indent=2), encoding="utf-8")
    (out_dir / "en.json").write_text(json.dumps(en_payload, ensure_ascii=False, indent=2), encoding="utf-8")
    (out_dir / "locales_index.json").write_text(
        json.dumps(
            {
                "default": "ru",
                "locales": [
                    {"code": "ru", "name": "Русский", "file": "ru.json"},
                    {"code": "en", "name": "English", "file": "en.json"},
                ],
            },
            ensure_ascii=False,
            indent=2,
        ),
        encoding="utf-8",
    )

    print(f"[locales] Wrote ru.json ({len(ru)} strings), en.json ({len(en)} strings), locales_index.json")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
