"""Read-only, simulator-only comparison. No screenshots from a real device."""
import sys, subprocess
from pathlib import Path
from PIL import Image, ImageChops, ImageFilter, ImageStat

out = Path(sys.argv[1])
references = Path('Docs/VisualReferences')
def luma(path):
    image = Image.open(path).convert("L")
    assert abs(image.height / image.width - 932 / 430) < 0.01, path
    return image.resize((430, 932), Image.Resampling.LANCZOS)

def screen_check(screen):
    image = luma(out / (screen + ".png"))
    ref = luma(references / (screen + ".jpg"))
    bottom = 600 if screen == "suggestions" else 913
    top = {"shields":440, "suggestions":270}.get(screen, 56)
    roi = (14, top, 416, bottom)
    def details(source):
        # The same translucent sheet can show a different area of the
        # wallpaper on each run. Remove the low-frequency background, then
        # compare text, dividers, icons and controls at their exact positions.
        source = source.crop(roi)
        return ImageChops.subtract(source, source.filter(ImageFilter.GaussianBlur(6)), offset=100)
    crop = details(image)
    delta = ImageChops.difference(crop, details(ref))
    error = ImageStat.Stat(delta).mean[0]
    changed = sum(delta.histogram()[45:]) / (delta.width*delta.height)
    print(f"{screen}: mean detail error {error:.2f}, changed pixels {changed:.2%}")
    assert error < 7 and changed < 0.04, f"Review visual changes to {screen}"
    assert ImageStat.Stat(crop).stddev[0] > 12, f"Blank {screen}"

def stream(name):
    try:
        from imageio_ffmpeg import get_ffmpeg_exe
        decoder = get_ffmpeg_exe()
    except ImportError:
        decoder = "ffmpeg"
    command = [decoder, '-v', 'error', '-i', str(out / (name + '.mp4')),
               '-vf', 'scale=86:186:flags=area,setpts=N', '-vsync', '0', '-pix_fmt', 'gray', '-f', 'rawvideo', '-']
    with subprocess.Popen(command, stdout=subprocess.PIPE) as reader:
        while True:
            pixels = reader.stdout.read(86*186)
            if not pixels: break
            yield Image.frombytes("L", (86,186), pixels)
        assert reader.wait() == 0

for name in ['settings','privacy','shields','suggestions','large']:
    screen_check(name)
large = luma(out / 'large.png')
assert ImageStat.Stat(ImageChops.difference(large,luma(out/'settings.png'))).mean[0] > 5, "Dynamic Type did not change"
if '--screens-only' in sys.argv: sys.exit(0)
dark = [ImageStat.Stat(i.crop((8,50,78,145))).mean[0] for i in stream("dark")]
assert len(dark) >= 3, "No usable page recording"
print(f"Dark Page: {len(dark)} recorded frames, brightest central viewport {max(dark):.1f}/255")
assert max(dark) < 110, "Bright page flash"
frames = [i.crop((6,24,80,106)) for i in stream("typing")]
deltas = [ImageStat.Stat(ImageChops.difference(a,b)).mean[0] for a,b in zip(frames, frames[1:])]
moving = sum(x>0.45 for x in deltas)
print(f"Suggestions: {moving} changing pairs across {len(frames)} recorded frames")
assert moving > 10, "Expected motion between ten query replacements"
