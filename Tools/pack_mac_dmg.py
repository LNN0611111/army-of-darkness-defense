#!/usr/bin/env python3
"""
Generate an authentic Army of Darkness Defense themed macOS DMG background
and build AOD-Mac.dmg with Finder icon-view window layout (.DS_Store).
"""
import math
import os
import shutil
import subprocess
import sys
import tempfile
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

PROJ_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Project", "source")
MENU_ART = os.path.join(PROJ_SRC, "assets/ui/menu")
HUD_ART = os.path.join(PROJ_SRC, "assets/ui/hud")
FONT_PATH = os.path.join(PROJ_SRC, "assets/fonts/DroidSerif-Bold.ttf")

# Logical Finder window size (points) and 2x Retina backing pixels (144 DPI)
WIN_W, WIN_H = 660, 420
SCALE = 2
W, H = WIN_W * SCALE, WIN_H * SCALE

# Exact Finder icon center coordinates (in logical points)
APP_POS = (182, 232)
APPS_POS = (478, 232)


def make_nine_patch(src: Image.Image, target_w: int, target_h: int, border: int) -> Image.Image:
    """Clean 9-slice scaling so carved stone bevels stay crisp at any size."""
    sw, sh = src.size
    b = min(border, sw // 3, sh // 3)
    dst = Image.new("RGBA", (target_w, target_h), (0, 0, 0, 0))
    # Corners
    dst.paste(src.crop((0, 0, b, b)), (0, 0))
    dst.paste(src.crop((sw - b, 0, sw, b)), (target_w - b, 0))
    dst.paste(src.crop((0, sh - b, b, sh)), (0, target_h - b))
    dst.paste(src.crop((sw - b, sh - b, sw, sh)), (target_w - b, target_h - b))
    # Edges
    mw = max(1, target_w - 2 * b)
    mh = max(1, target_h - 2 * b)
    dst.paste(src.crop((b, 0, sw - b, b)).resize((mw, b), Image.LANCZOS), (b, 0))
    dst.paste(src.crop((b, sh - b, sw - b, sh)).resize((mw, b), Image.LANCZOS), (b, target_h - b))
    dst.paste(src.crop((0, b, b, sh - b)).resize((b, mh), Image.LANCZOS), (0, b))
    dst.paste(src.crop((sw - b, b, sw, sh - b)).resize((b, mh), Image.LANCZOS), (target_w - b, b))
    # Center
    dst.paste(src.crop((b, b, sw - b, sh - b)).resize((mw, mh), Image.LANCZOS), (b, b))
    return dst


def generate_bg(out_path: str) -> None:
    os.makedirs(os.path.dirname(out_path), exist_ok=True)

    # 1. Atmospheric backdrop from official castle_front_wide.png
    bg_src_path = os.path.join(MENU_ART, "retail/castle_front_wide.png")
    if not os.path.exists(bg_src_path):
        bg_src_path = os.path.join(MENU_ART, "options_screen_bg_clean.webp")
    raw_bg = Image.open(bg_src_path).convert("RGBA")
    # Center-crop to 660:420 aspect
    bw, bh = raw_bg.size
    target_aspect = W / H
    if bw / bh > target_aspect:
        nw = int(bh * target_aspect)
        x0 = (bw - nw) // 2
        cropped = raw_bg.crop((x0, 0, x0 + nw, bh))
    else:
        nh = int(bw / target_aspect)
        y0 = (bh - nh) // 2
        cropped = raw_bg.crop((0, y0, bw, y0 + nh))
    canvas = cropped.resize((W, H), Image.LANCZOS)
    canvas = ImageEnhance.Brightness(canvas).enhance(0.46)
    canvas = ImageEnhance.Contrast(canvas).enhance(1.12)
    canvas = canvas.filter(ImageFilter.GaussianBlur(radius=3.5))

    # Rich dark gothic radial vignette + warm ember glow at center
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ov_px = overlay.load()
    cx, cy = W * 0.5, H * 0.52
    for y in range(H):
        ny = (y - cy) / (H * 0.62)
        for x in range(W):
            nx = (x - cx) / (W * 0.58)
            r = math.sqrt(nx * nx + ny * ny)
            vig = min(1.0, max(0.0, (r - 0.35) / 0.85))
            a_dark = int((0.18 + 0.64 * (vig ** 1.6)) * 255)
            ov_px[x, y] = (10, 8, 7, a_dark)
    canvas = Image.alpha_composite(canvas, overlay)

    # Warm torchlight ambient bloom behind the central arrow & logo
    bloom = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bdraw = ImageDraw.Draw(bloom)
    for rad, alpha in [(290, 26), (190, 34), (110, 38)]:
        bdraw.ellipse((W // 2 - rad, int(H * 0.54) - rad, W // 2 + rad, int(H * 0.54) + rad), fill=(220, 145, 42, alpha))
    bloom = bloom.filter(ImageFilter.GaussianBlur(radius=45))
    canvas = Image.alpha_composite(canvas, bloom)

    # 2. Carved iron + antique-gold double border matching AoD Upgrades gold frame
    draw = ImageDraw.Draw(canvas)
    pad = 18
    draw.rectangle((pad, pad, W - pad, H - pad), outline=(42, 36, 30, 235), width=10)
    draw.rectangle((pad + 6, pad + 6, W - pad - 6, H - pad - 6), outline=(152, 114, 57, 240), width=5)
    draw.rectangle((pad + 10, pad + 10, W - pad - 10, H - pad - 10), outline=(242, 215, 131, 210), width=2)

    # Corner iron rivets
    for rx, ry in [(pad + 14, pad + 14), (W - pad - 14, pad + 14), (pad + 14, H - pad - 14), (W - pad - 14, H - pad - 14)]:
        draw.ellipse((rx - 9, ry - 9, rx + 9, ry + 9), fill=(26, 22, 18, 255), outline=(186, 146, 72, 240), width=2)
        draw.ellipse((rx - 4, ry - 4, rx + 4, ry + 4), fill=(235, 198, 102, 235))

    # 3. Official Army of Darkness Defense Title Logo at top center
    logo_path = os.path.join(MENU_ART, "logo.webp")
    if os.path.exists(logo_path):
        logo = Image.open(logo_path).convert("RGBA")
        # Trim transparent padding
        bbox = logo.getbbox()
        if bbox:
            logo = logo.crop(bbox)
        target_lh = 200
        target_lw = int(logo.width * (target_lh / logo.height))
        if target_lw > 760:
            target_lw = 760
            target_lh = int(logo.height * (target_lw / logo.width))
        logo = logo.resize((target_lw, target_lh), Image.LANCZOS)
        lx = (W - target_lw) // 2
        ly = 40
        # Soft drop shadow under logo
        lsh = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        shadow_sil = Image.new("RGBA", logo.size, (0, 0, 0, 190))
        lsh.paste(shadow_sil, (lx, ly + 8), logo.split()[3])
        lsh = lsh.filter(ImageFilter.GaussianBlur(radius=14))
        canvas = Image.alpha_composite(canvas, lsh)
        canvas.alpha_composite(logo, (lx, ly))

    # 4. Two Symmetric Chiseled Stone Pedestal Slots (built from native selection_box.webp's stone slate + matching 4-sided bevel)
    sbox_path = os.path.join(HUD_ART, "selection_box.webp")
    sbox_raw = Image.open(sbox_path).convert("RGBA")
    # Build a symmetric 4-sided bevel tile by mirroring the clean bottom bezel to the top (removing the empty title-bar stripe)
    body = sbox_raw.crop((0, 56, sbox_raw.width, sbox_raw.height))
    top_bezel = body.crop((0, body.height - 28, body.width, body.height)).transpose(Image.FLIP_TOP_BOTTOM)
    sbox = Image.new("RGBA", (body.width, body.height + 28), (0, 0, 0, 0))
    sbox.paste(top_bezel, (0, 0))
    sbox.paste(body, (0, 28))
    slot_w, slot_h = 336, 324
    stone_slot = make_nine_patch(sbox, slot_w, slot_h, 36)
    # Subtle antique-gold inner hairline rim inside each stone pedestal
    sdraw = ImageDraw.Draw(stone_slot)
    sdraw.rectangle((14, 14, slot_w - 15, slot_h - 15), outline=(188, 146, 74, 165), width=3)

    for px_pt, py_pt in [APP_POS, APPS_POS]:
        sx = px_pt * SCALE - slot_w // 2
        sy = py_pt * SCALE - slot_h // 2 + 12
        # Drop shadow
        sh = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle((sx + 6, sy + 12, sx + slot_w + 6, sy + slot_h + 12), radius=14, fill=(0, 0, 0, 175))
        sh = sh.filter(ImageFilter.GaussianBlur(radius=16))
        canvas = Image.alpha_composite(canvas, sh)
        canvas.alpha_composite(stone_slot, (sx, sy))

    # 5. Forged Antique-Gold & Iron Gothic Arrow between pedestals
    acx, acy = W // 2, APP_POS[1] * SCALE + 12
    arrow_pts = [
        (acx - 74, acy - 26),
        (acx + 2, acy - 26),
        (acx + 2, acy - 58),
        (acx + 82, acy),
        (acx + 2, acy + 58),
        (acx + 2, acy + 26),
        (acx - 74, acy + 26),
    ]
    ash = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(ash).polygon([(x, y + 8) for x, y in arrow_pts], fill=(0, 0, 0, 195))
    ash = ash.filter(ImageFilter.GaussianBlur(radius=12))
    canvas = Image.alpha_composite(canvas, ash)

    # Metallic gold gradient clipped to arrow polygon
    amask = Image.new("L", (W, H), 0)
    ImageDraw.Draw(amask).polygon(arrow_pts, fill=255)
    agrad = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    apx = agrad.load()
    for y in range(acy - 62, acy + 62):
        t = (y - (acy - 58)) / 116.0
        t = max(0.0, min(1.0, t))
        if t < 0.45:
            u = t / 0.45
            r = int(252 - 18 * u)
            g = int(222 - 34 * u)
            b = int(124 - 62 * u)
        else:
            u = (t - 0.45) / 0.55
            r = int(234 - 84 * u)
            g = int(188 - 88 * u)
            b = int(62 - 36 * u)
        for x in range(acx - 78, acx + 86):
            apx[x, y] = (r, g, b, 255)
    canvas.paste(agrad, (0, 0), amask)
    adraw = ImageDraw.Draw(canvas)
    adraw.polygon(arrow_pts, outline=(36, 26, 16, 255), width=6)
    # Crisp top specular bevel highlight inside shaft
    adraw.line([(acx - 64, acy - 16), (acx + 12, acy - 16)], fill=(255, 245, 196, 190), width=4)

    # 6. Bottom Stone Plaque with embossed serif install caption
    plaque_src = Image.open(os.path.join(MENU_ART, "upgrade_button_blank.webp")).convert("RGBA")
    pw, ph = 820, 86
    plaque = make_nine_patch(plaque_src, pw, ph, 26)
    plaque = ImageEnhance.Brightness(plaque).enhance(0.86)
    px0 = (W - pw) // 2
    py0 = H - ph - 44
    psh = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(psh).rectangle((px0 + 4, py0 + 8, px0 + pw + 4, py0 + ph + 8), fill=(0, 0, 0, 175))
    psh = psh.filter(ImageFilter.GaussianBlur(radius=12))
    canvas = Image.alpha_composite(canvas, psh)
    canvas.alpha_composite(plaque, (px0, py0))

    draw = ImageDraw.Draw(canvas)
    draw.rectangle((px0 + 4, py0 + 4, px0 + pw - 5, py0 + ph - 5), outline=(172, 134, 68, 170), width=2)
    font = ImageFont.truetype(FONT_PATH, 36)
    caption = "Drag AOD into Applications to install"
    tb = draw.textbbox((0, 0), caption, font=font)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    tx = (W - tw) // 2
    ty = py0 + (ph - th) // 2 - tb[1] - 2
    # Embossed dark outline + warm antique gold ink
    for ox, oy in [(-3, 0), (3, 0), (0, -3), (0, 3), (-2, -2), (2, 2), (-2, 2), (2, -2), (2, 5)]:
        draw.text((tx + ox, ty + oy), caption, font=font, fill=(14, 10, 8, 235))
    draw.text((tx, ty), caption, font=font, fill=(247, 224, 152, 255))

    # Save at 144 DPI so macOS Finder renders the 1320x840 Retina image at exact 660x420 pt!
    canvas.convert("RGB").save(out_path, format="PNG", dpi=(144, 144), optimize=True)
    print(f"[dmg] Generated AoD DMG background: {out_path} ({W}x{H} @ 144 DPI -> {WIN_W}x{WIN_H} pt)")


def build_styled_dmg(src_folder: str, out_dmg: str, vol_name: str = "Army of Darkness Defense") -> None:
    bg_path = os.path.join(src_folder, ".background", "bg.png")
    generate_bg(bg_path)

    # Build a temporary read-write DMG, apply Finder icon-view styling + .DS_Store, then compress to UDZO.
    with tempfile.TemporaryDirectory(prefix="aod_dmg_") as tmp:
        rw_dmg = os.path.join(tmp, "rw.dmg")
        subprocess.run(
            ["hdiutil", "create", "-volname", vol_name, "-srcfolder", src_folder,
             "-fs", "HFS+", "-fsargs", "-c c=64,a=16,e=16", "-format", "UDRW", "-ov", rw_dmg],
            check=True,
        )
        mount_pt = os.path.join(tmp, "mnt")
        os.makedirs(mount_pt, exist_ok=True)
        att = subprocess.run(
            ["hdiutil", "attach", "-readwrite", "-noverify", "-noautoopen", "-mountpoint", mount_pt, rw_dmg],
            capture_output=True, text=True, check=True,
        )
        dev = None
        for line in att.stdout.splitlines():
            if line.startswith("/dev/"):
                dev = line.split()[0]
                break
        try:
            # Hide .background folder cleanly
            subprocess.run(["SetFile", "-a", "V", os.path.join(mount_pt, ".background")], check=False)
            # Apply Finder window bounds, icon view, background picture & exact icon coordinates
            applescript = f'''
tell application "Finder"
    tell disk (POSIX file "{mount_pt}" as alias)
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {{200, 140, {200 + WIN_W}, {140 + WIN_H}}}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 108
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:bg.png"
        set position of item "AOD.app" of container window to {{{APP_POS[0]}, {APP_POS[1]}}}
        set position of item "Applications" of container window to {{{APPS_POS[0]}, {APPS_POS[1]}}}
        close
        open
        update without registering applications
        delay 1.5
        close
    end tell
end tell
'''
            res = subprocess.run(["osascript", "-e", applescript], capture_output=True, text=True)
            if res.returncode == 0:
                print("[dmg] Applied Finder AoD icon-view layout (.DS_Store) cleanly.")
            else:
                print("[dmg] Warning: osascript Finder styling returned non-zero:", res.stderr.strip())
            subprocess.run(["sync"], check=False)
        finally:
            if dev:
                subprocess.run(["hdiutil", "detach", dev, "-force"], check=False)
            else:
                subprocess.run(["hdiutil", "detach", mount_pt, "-force"], check=False)

        if os.path.exists(out_dmg):
            os.remove(out_dmg)
        subprocess.run(
            ["hdiutil", "convert", rw_dmg, "-format", "UDZO", "-imagekey", "zlib-level=9", "-o", out_dmg],
            check=True,
        )
        print(f"[dmg] Built styled compressed DMG: {out_dmg}")


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--bg-only":
        generate_bg(sys.argv[2])
    else:
        src = sys.argv[1] if len(sys.argv) > 1 else "build_out/mac_dmg_root"
        out = sys.argv[2] if len(sys.argv) > 2 else "build_out/AOD-Mac.dmg"
        build_styled_dmg(src, out)
