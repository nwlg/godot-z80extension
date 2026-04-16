#!/usr/bin/env python3
"""
Penguin Adventure — VRAM extractor
Conecta al openMSX en ejecución via socket Unix, carga un replay .omr,
hace seek a timestamps dados, vuelca VRAM y genera:
  - sprites_<escena>.bin   (2048 bytes raw, sprite generator table)
  - sprites_<escena>.png   (spritesheet 16×16 sprites, Layout B TMS9918A)
  - tiles_<escena>.bin     (6144 bytes raw, pattern table Screen 2)
  - colors_<escena>.bin    (6144 bytes raw, color table Screen 2)
  - tiles_<escena>.png     (tilesheet con colores Screen 2)

Uso:
  python3 pa_extractor.py --replay <fichero.omr> --scenes <fichero.txt> --out <directorio>
  python3 pa_extractor.py --dump-now <nombre_escena> --out <directorio>

Formato fichero de escenas (una por línea):
  <segundos> <nombre_escena>
  Ejemplo:
    5.0   intro
    23.5  fase01
    45.0  tienda
"""

import socket
import time
import os
import sys
import argparse
from pathlib import Path
from PIL import Image

# ── Configuración ─────────────────────────────────────────────────────────────

SOCKET_DIR   = "/tmp/openmsx-bitvision"
VRAM_TMPFILE = "/tmp/pa_vram_dump.bin"

# Tamaños y direcciones VRAM — Penguin Adventure layout (no estándar):
#   R#6=0x03 → Sprite Gen  @ 0x1800  (3 × 0x800)
#   R#4=0x07 → Pattern Gen @ 0x2000  (bit2=1 → 0x2000)
#   R#3=0x7F → Color Table @ 0x0000  (bit7=0 → 0x0000)
SPRITE_GEN_ADDR  = 0x1800   # Sprite generator table
SPRITE_GEN_SIZE  = 0x0800   # 2048 bytes (64 sprites × 32 bytes)
PATTERN_ADDR     = 0x2000   # Pattern generator table (Screen 2, 3 banks)
PATTERN_SIZE     = 0x1800   # 6144 bytes
COLOR_ADDR       = 0x0000   # Color table (Screen 2, 3 banks)
COLOR_SIZE       = 0x1800   # 6144 bytes

# Paleta TMS9918A (MSX1) — índices 0-15
PALETTE = [
    (  0,   0,   0),  # 0  Transparent (se trata como negro)
    (  0,   0,   0),  # 1  Black
    ( 33, 200,  66),  # 2  Medium Green
    ( 94, 220, 120),  # 3  Light Green
    ( 84,  85, 237),  # 4  Dark Blue
    (125, 118, 252),  # 5  Light Blue
    (212,  82,  77),  # 6  Dark Red
    ( 66, 235, 245),  # 7  Cyan
    (252,  85,  84),  # 8  Medium Red
    (255, 121, 120),  # 9  Light Red
    (212, 193,  84),  # 10 Dark Yellow
    (230, 206, 128),  # 11 Light Yellow
    ( 33, 176,  59),  # 12 Dark Green
    (201,  91, 186),  # 13 Magenta
    (204, 204, 204),  # 14 Gray
    (255, 255, 255),  # 15 White
]

# ── Comunicación con openMSX ───────────────────────────────────────────────────

def find_socket():
    """Encuentra el socket Unix de openMSX activo."""
    if not os.path.isdir(SOCKET_DIR):
        raise RuntimeError(f"No se encuentra {SOCKET_DIR}. ¿Está openMSX abierto?")
    sockets = [f for f in os.listdir(SOCKET_DIR) if f.startswith("socket.")]
    if not sockets:
        raise RuntimeError(f"No hay socket openMSX en {SOCKET_DIR}")
    return os.path.join(SOCKET_DIR, sorted(sockets)[-1])


class OpenMSXConn:
    def __init__(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.connect(find_socket())
        self.sock.settimeout(15)
        self._read_until(b'<openmsx-output>')

    def _read_until(self, marker):
        data = b''
        while marker not in data:
            try:
                data += self.sock.recv(4096)
            except socket.timeout:
                break
        return data

    def cmd(self, command):
        """Envía un comando TCL, devuelve el resultado como string."""
        payload = f'<command>{_xml_escape(command)}</command>\n'
        self.sock.send(payload.encode())
        resp = self._read_until(b'</reply>')
        # Parsea <reply result="ok|nok">...</reply>
        import re
        m = re.search(rb'<reply result="(ok|nok)"[^>]*>(.*?)</reply>', resp, re.DOTALL)
        if not m:
            return resp.decode(errors='replace').strip()
        content = _xml_unescape(m.group(2).decode(errors='replace').strip())
        if m.group(1) == b'nok':
            raise RuntimeError(f"openMSX error: {content}")
        return content

    def close(self):
        self.sock.close()


def _xml_escape(s):
    return s.replace('&','&amp;').replace('<','&lt;').replace('>','&gt;').replace('"','&quot;')

def _xml_unescape(s):
    return s.replace('&amp;','&').replace('&lt;','<').replace('&gt;','>').replace('&quot;','"').replace('&apos;',"'")


# ── Operaciones con el emulador ────────────────────────────────────────────────

def load_replay(conn, omr_path):
    """Carga un replay .omr y pausa."""
    print(f"  Cargando replay: {omr_path}")
    result = conn.cmd(f'reverse loadreplay "{omr_path}"')
    print(f"  → {result[:80]}")
    time.sleep(0.5)

def goto_time(conn, seconds):
    """Hace seek al timestamp indicado (en segundos)."""
    print(f"  Seek a t={seconds:.1f}s ...")
    conn.cmd(f'reverse goto {seconds}')
    time.sleep(0.3)

def dump_vram(conn):
    """Vuelca los 16KB de VRAM a un fichero temporal. Devuelve bytes."""
    tcl = (
        f'set _f [open "{VRAM_TMPFILE}" "wb"]; '
        f'puts -nonewline $_f [debug read_block "VRAM" 0 16384]; '
        f'close $_f'
    )
    conn.cmd(tcl)
    with open(VRAM_TMPFILE, 'rb') as f:
        data = f.read()
    if len(data) != 16384:
        raise RuntimeError(f"VRAM dump incompleto: {len(data)} bytes (esperados 16384)")
    return data


# ── Extracción de sprites ──────────────────────────────────────────────────────

def extract_sprites(vram, out_prefix):
    """
    Sprite generator table: 0x3800-0x3FFF (2048 bytes = 64 sprites × 32 bytes)
    TMS9918A Layout B (quadrants) para sprites 16×16:
      bytes  0- 7 → quadrant Top-Left     (filas 0-7,  cols 0-7)
      bytes  8-15 → quadrant Top-Right    (filas 0-7,  cols 8-15)
      bytes 16-23 → quadrant Bottom-Left  (filas 8-15, cols 0-7)
      bytes 24-31 → quadrant Bottom-Right (filas 8-15, cols 8-15)
    """
    sprite_data = vram[SPRITE_GEN_ADDR : SPRITE_GEN_ADDR + SPRITE_GEN_SIZE]

    # Binario raw
    bin_path = f"{out_prefix}_sprites.bin"
    with open(bin_path, 'wb') as f:
        f.write(sprite_data)

    # Cuenta sprites no vacíos para saber cuántas filas necesitamos
    n_sprites = SPRITE_GEN_SIZE // 32  # siempre 64
    cols = 16
    rows = (n_sprites + cols - 1) // cols  # 4 filas para 64 sprites

    img_w = cols * 16
    img_h = rows * 16
    img = Image.new('RGBA', (img_w, img_h), (30, 30, 30, 255))
    pixels = img.load()

    for spr_idx in range(n_sprites):
        base = spr_idx * 32
        sx = (spr_idx % cols) * 16
        sy = (spr_idx // cols) * 16

        # Dibuja los 4 quadrants — layout TMS9918A: primero col izq (TL+BL), luego col der (TR+BR)
        _draw_quadrant(pixels, sprite_data, base +  0, sx,     sy)      # TL (filas 0-7,  cols 0-7)
        _draw_quadrant(pixels, sprite_data, base +  8, sx,     sy + 8)  # BL (filas 8-15, cols 0-7)
        _draw_quadrant(pixels, sprite_data, base + 16, sx + 8, sy)      # TR (filas 0-7,  cols 8-15)
        _draw_quadrant(pixels, sprite_data, base + 24, sx + 8, sy + 8)  # BR (filas 8-15, cols 8-15)

    png_path = f"{out_prefix}_sprites.png"
    img.save(png_path)
    print(f"  ✓ {bin_path}  ({n_sprites} sprites)")
    print(f"  ✓ {png_path}  ({img_w}×{img_h})")


def _draw_quadrant(pixels, data, base_offset, dx, dy):
    """Dibuja un quadrant 8×8 en blanco (RGBA) sobre el canvas."""
    for row in range(8):
        byte = data[base_offset + row]
        for col in range(8):
            if byte & (0x80 >> col):
                pixels[dx + col, dy + row] = (255, 255, 255, 255)


# ── Extracción de tiles (Screen 2) ────────────────────────────────────────────

def extract_tiles(vram, out_prefix):
    """
    Screen 2 tiles:
      Pattern table: 0x0000-0x17FF (3 bancos × 256 tiles × 8 bytes)
      Color table:   0x2000-0x37FF (3 bancos × 256 tiles × 8 bytes)
    Cada tile: 8×8 píxeles, color por fila (high nibble = FG, low nibble = BG)
    Tilesheet: 32 tiles por fila, 24 filas = 768 tiles total (256×192 px)
    """
    pat_data = vram[PATTERN_ADDR : PATTERN_ADDR + PATTERN_SIZE]
    col_data = vram[COLOR_ADDR   : COLOR_ADDR   + COLOR_SIZE]

    # Binarios raw
    pat_path = f"{out_prefix}_tiles_pat.bin"
    col_path = f"{out_prefix}_tiles_col.bin"
    with open(pat_path, 'wb') as f: f.write(pat_data)
    with open(col_path, 'wb') as f: f.write(col_data)

    n_tiles = PATTERN_SIZE // 8  # 768
    cols_t  = 32
    rows_t  = (n_tiles + cols_t - 1) // cols_t  # 24

    img_w = cols_t * 8
    img_h = rows_t * 8
    img = Image.new('RGB', (img_w, img_h), (0, 0, 0))
    pixels = img.load()

    for tile_idx in range(n_tiles):
        pat_off = tile_idx * 8
        col_off = tile_idx * 8
        tx = (tile_idx % cols_t) * 8
        ty = (tile_idx // cols_t) * 8

        for row in range(8):
            byte      = pat_data[pat_off + row]
            color_b   = col_data[col_off + row]
            fg = (color_b >> 4) & 0x0F
            bg =  color_b       & 0x0F
            fg_rgb = PALETTE[fg]
            bg_rgb = PALETTE[bg]
            for col in range(8):
                on = bool(byte & (0x80 >> col))
                pixels[tx + col, ty + row] = fg_rgb if on else bg_rgb

    png_path = f"{out_prefix}_tiles.png"
    img.save(png_path)
    print(f"  ✓ {pat_path}")
    print(f"  ✓ {col_path}")
    print(f"  ✓ {png_path}  ({img_w}×{img_h}, {n_tiles} tiles)")


# ── Main ───────────────────────────────────────────────────────────────────────

def process_scene(conn, scene_name, out_dir):
    """Vuelca VRAM y genera todos los ficheros para una escena."""
    print(f"\n── Escena: {scene_name} ──")
    prefix = os.path.join(out_dir, scene_name)
    vram = dump_vram(conn)
    extract_sprites(vram, prefix)
    extract_tiles(vram, prefix)


def main():
    parser = argparse.ArgumentParser(description='Penguin Adventure VRAM extractor')
    parser.add_argument('--replay',    help='Fichero .omr de replay openMSX')
    parser.add_argument('--scenes',    help='Fichero texto: "<segundos> <nombre>" por línea')
    parser.add_argument('--dump-now',  metavar='NOMBRE', help='Vuelca VRAM del estado actual')
    parser.add_argument('--out',       default='.', help='Directorio de salida (default: .)')
    args = parser.parse_args()

    os.makedirs(args.out, exist_ok=True)

    print("Conectando a openMSX...")
    conn = OpenMSXConn()
    machine = conn.cmd('machine')
    print(f"  Conectado: {machine}")

    try:
        if args.dump_now:
            # Dump instantáneo del estado actual
            process_scene(conn, args.dump_now, args.out)

        elif args.replay and args.scenes:
            # Modo replay: carga omr y hace seek a cada timestamp
            load_replay(conn, os.path.abspath(args.replay))

            with open(args.scenes) as f:
                lines = [l.strip() for l in f if l.strip() and not l.startswith('#')]

            for line in lines:
                parts = line.split(None, 1)
                if len(parts) != 2:
                    print(f"  [!] Línea ignorada: {line!r}")
                    continue
                t_str, scene_name = parts
                try:
                    t = float(t_str)
                except ValueError:
                    print(f"  [!] Timestamp inválido: {t_str!r}")
                    continue

                goto_time(conn, t)
                process_scene(conn, scene_name, args.out)

        else:
            parser.print_help()

    finally:
        conn.close()
        if os.path.exists(VRAM_TMPFILE):
            os.remove(VRAM_TMPFILE)

    print("\n✓ Extracción completada.")


if __name__ == '__main__':
    main()
