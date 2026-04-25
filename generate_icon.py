#!/usr/bin/env python3
"""
Генератор иконки TARS для iOS.
Воспроизводит стиль логотипа: тёмный фон, белый TARS, золотой акцент на A.

Запуск: python3 generate_icon.py
Требует: pip install Pillow
"""

from PIL import Image, ImageDraw, ImageFont
import os, sys

SIZE    = 1024
BG      = (12, 12, 15, 255)       # #0C0C0F — почти чёрный с холодным подтоном
WHITE   = (235, 235, 245, 255)    # чуть тёплый белый, как в логотипе
GOLD    = (200, 165, 55, 255)     # #C8A537 — золото из логотипа

OUT = os.path.join(
    os.path.dirname(__file__),
    "QCSDKDemo", "Assets.xcassets", "AppIcon.appiconset", "TARS_Icon.png"
)

# ── Выбор шрифта ────────────────────────────────────────────────────────────
# Пробуем в порядке предпочтения: жирные/ультражирные шрифты macOS
FONT_CANDIDATES = [
    # SF Pro Display / Compact Black (установлены с Xcode)
    "/System/Library/Fonts/SFNS.ttf",
    "/System/Library/Fonts/SFCompact.ttf",
    "/System/Library/Fonts/NewYork.ttf",
    # HelveticaNeue Black (встроен в macOS)
    "/System/Library/Fonts/HelveticaNeue.ttc",
    "/System/Library/Fonts/Helvetica.ttc",
    # Arial Bold (fallback)
    "/Library/Fonts/Arial Bold.ttf",
    "/Library/Fonts/Arial.ttf",
]

def load_font(size: int):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            try:
                # Для .ttc пробуем index=1 (Bold) и index=0
                if path.endswith(".ttc"):
                    for idx in (3, 2, 1, 0):
                        try:
                            return ImageFont.truetype(path, size, index=idx)
                        except Exception:
                            continue
                else:
                    return ImageFont.truetype(path, size)
            except Exception:
                continue
    print("⚠️  Системный шрифт не найден, используем встроенный.")
    return ImageFont.load_default()

# ── Генерация ────────────────────────────────────────────────────────────────

def build_icon(size: int = SIZE) -> Image.Image:
    img  = Image.new("RGBA", (size, size), BG)
    draw = ImageDraw.Draw(img)
    scale = size / 1024

    font_size = int(310 * scale)
    font = load_font(font_size)

    text = "TARS"
    bbox = draw.textbbox((0, 0), text, font=font)
    tw   = bbox[2] - bbox[0]
    th   = bbox[3] - bbox[1]

    # Центрируем текст чуть выше центра (оставляем место для акцента снизу)
    tx = (size - tw) // 2 - bbox[0]
    ty = (size - th) // 2 - bbox[1] - int(18 * scale)

    # ── Рисуем "TARS" белым ──────────────────────────────────────────────────
    draw.text((tx, ty), text, fill=WHITE, font=font)

    # ── Вычисляем позицию буквы A ────────────────────────────────────────────
    # Измеряем ширину "T" и "TA" чтобы найти левую и правую границы A
    t_bbox  = draw.textbbox((0, 0), "T",  font=font)
    ta_bbox = draw.textbbox((0, 0), "TA", font=font)
    a_left  = tx + (t_bbox[2]  - t_bbox[0])
    a_right = tx + (ta_bbox[2] - ta_bbox[0])
    a_mid_x = (a_left + a_right) // 2

    # Золотой штрих — на высоте перекладины A (примерно 42% высоты буквы от низа)
    crossbar_y = ty + th - int(th * 0.42)
    bar_half_w = int((a_right - a_left) * 0.30)
    bar_h      = max(2, int(4 * scale))

    draw.rectangle(
        [a_mid_x - bar_half_w, crossbar_y,
         a_mid_x + bar_half_w, crossbar_y + bar_h],
        fill=GOLD
    )

    # Золотая точка — над вершиной A (как в логотипе)
    dot_r = max(3, int(7 * scale))
    dot_y = ty + int(8 * scale)
    draw.ellipse(
        [a_mid_x - dot_r, dot_y - dot_r,
         a_mid_x + dot_r, dot_y + dot_r],
        fill=GOLD
    )

    return img


def main():
    print("Генерируем иконку TARS…")
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    icon = build_icon(SIZE)
    icon.save(OUT, "PNG")
    print(f"✅  Сохранено: {OUT}")
    print("Теперь перестрой проект в Xcode — иконка подтянется автоматически.")


if __name__ == "__main__":
    main()
