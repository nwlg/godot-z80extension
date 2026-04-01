import sys
from PIL import Image

# === CONSTANTES (puedes cambiarlas libremente) ===
TILE_PATTERNS_ADDR = 0x0000      # Tabla de patrones de tiles (256 * 8 bytes)
SPRITE_PATTERNS_ADDR = 0x3800    # Tabla de sprites (64 * 32 bytes)
COLOR_TABLE_ADDR = 0x2000        # Tabla de colores de tiles SCREEN 1

# Paleta TMS9918A (MSX1) fiel al hardware
PALETTE = [
    (0x00, 0x00, 0x00), (0x00, 0x00, 0x00), (0x21, 0xC8, 0x42), (0x57, 0xFF, 0x63),
    (0x21, 0x21, 0xFF), (0x4C, 0x4C, 0xFF), (0xD0, 0x00, 0x00), (0x00, 0xFF, 0xFF),
    (0xFF, 0x21, 0x21), (0xFF, 0x4C, 0x4C), (0xD0, 0xD0, 0x00), (0xFF, 0xFF, 0x4C),
    (0x00, 0x90, 0x00), (0xD0, 0x00, 0xD0), (0x80, 0x80, 0x80), (0xFF, 0xFF, 0xFF)
]

def extraer_tileset(vram):
    """Tileset 128x128 con colores SCREEN 1 (sin cambios, ya estaba bien)"""
    img = Image.new("RGB", (128, 128), (0, 0, 0))
    pixels = img.load()

    for ty in range(16):
        for tx in range(16):
            tile_idx = ty * 16 + tx
            group = tile_idx // 8
            color_byte = vram[COLOR_TABLE_ADDR + group]
            fg = (color_byte >> 4) & 0x0F
            bg = color_byte & 0x0F

            offset = TILE_PATTERNS_ADDR + tile_idx * 8
            for y in range(8):
                byte_val = vram[offset + y]
                for x in range(8):
                    color = PALETTE[fg] if (byte_val & (0x80 >> x)) else PALETTE[bg]
                    pixels[tx * 8 + x, ty * 8 + y] = color
    return img


def extraer_sprites(vram):
    """Sprites 16x16 → imagen 256×64 (16 sprites por fila × 4 filas)
    Orden CORRECTO según TMS9918A (MSX1 SCREEN 1 / SCREEN 2):
    Bytes  0-7  → Top-Left
    Bytes  8-15 → Bottom-Left
    Bytes 16-23 → Top-Right
    Bytes 24-31 → Bottom-Right"""
    img = Image.new("RGB", (256, 64), (0, 0, 0))
    pixels = img.load()

    for spr_row in range(4):      # 4 filas
        for spr_col in range(16): # 16 sprites por fila
            spr_idx = spr_row * 16 + spr_col
            base = SPRITE_PATTERNS_ADDR + spr_idx * 32

            # Función auxiliar para dibujar un patrón 8x8
            def dibujar_8x8(offset_pat, dx, dy):
                for y in range(8):
                    byte = vram[base + offset_pat + y]
                    for x in range(8):
                        if byte & (0x80 >> x):  # píxel encendido
                            px = spr_col * 16 + dx + x
                            py = spr_row * 16 + dy + y
                            pixels[px, py] = (255, 255, 255)

            # Orden exacto del hardware
            dibujar_8x8( 0, 0, 0)   # Top-Left
            dibujar_8x8( 8, 0, 8)   # Bottom-Left
            dibujar_8x8(16, 8, 0)   # Top-Right
            dibujar_8x8(24, 8, 8)   # Bottom-Right

    return img


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Uso: python msx1_vram_extract.py <archivo_vram_16kb.bin>")
        print("   Genera: tileset.png (128x128) + sprites.png (256x64)")
        sys.exit(1)

    input_file = sys.argv[1]

    try:
        with open(input_file, "rb") as f:
            vram = f.read()

        if len(vram) != 16384:
            print("❌ Error: El fichero debe tener exactamente 16 KB (16384 bytes)")
            sys.exit(1)

        print(f"Procesando VRAM de 16 KB (SCREEN 1)...")
        print(f"   • Tileset          desde 0x{TILE_PATTERNS_ADDR:04X}")
        print(f"   • Sprites (64×16x16) desde 0x{SPRITE_PATTERNS_ADDR:04X}")

        tileset_img = extraer_tileset(vram)
        sprites_img = extraer_sprites(vram)

        tileset_img.save("tileset.png")
        sprites_img.save("sprites.png")

        print("✅ ¡Listo!")
        print("   • tileset.png  → 128×128 (tiles con colores SCREEN 1)")
        print("   • sprites.png  → 256×64   (64 sprites 16×16, blanco sobre negro)")

    except Exception as e:
        print(f"❌ Error: {e}")
