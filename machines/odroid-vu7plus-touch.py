"""Present the ODROID-VU7 Plus touch panel as a multitouch input device.

The panel (USB 16b4:0705) is no HID digitizer. It sends 25-byte vendor
frames, which the kernel only exposes through hidraw. This reads the frames
and replays them through uinput.

Frame layout, from Hardkernel's dwav-usb-mt driver, coordinates big endian:

    0      0xAA
    1      non-zero while any finger touches
    2-5    x, y of finger 1
    6      0xBB
    7      bit n set: finger n+1 touches
    8-23   y, x of fingers 2 to 5
    24     0xCC
"""

import struct
import sys

from evdev import AbsInfo, UInput, ecodes as e

WIDTH, HEIGHT = 1024, 600
FINGERS = 5
# The active area is about 154 x 86 mm.
UNITS_PER_MM = 7
FRAME = struct.Struct(">BBHHBB8HB")


def touches(frame):
    """Return the touching fingers of one frame as {slot: (x, y)}."""
    _, press, x1, y1, _, ids, *rest, _ = FRAME.unpack(frame)
    if not press:
        return {}
    points = [(x1, y1)] + [(rest[i + 1], rest[i]) for i in range(0, 8, 2)]
    return {
        slot: (x, y)
        for slot, (x, y) in enumerate(points)
        if ids >> slot & 1 and x < WIDTH and y < HEIGHT
    }


def axis(code, maximum, resolution=0):
    return code, AbsInfo(0, 0, maximum, 0, 0, resolution)


def main(path):
    ui = UInput(
        {
            e.EV_KEY: [e.BTN_TOUCH],
            e.EV_ABS: [
                axis(e.ABS_X, WIDTH - 1, UNITS_PER_MM),
                axis(e.ABS_Y, HEIGHT - 1, UNITS_PER_MM),
                axis(e.ABS_MT_SLOT, FINGERS - 1),
                axis(e.ABS_MT_TRACKING_ID, 0xFFFF),
                axis(e.ABS_MT_POSITION_X, WIDTH - 1, UNITS_PER_MM),
                axis(e.ABS_MT_POSITION_Y, HEIGHT - 1, UNITS_PER_MM),
            ],
        },
        name="ODROID-VU7 Plus touch",
        vendor=0x16B4,
        product=0x0705,
        input_props=[e.INPUT_PROP_DIRECT],
    )
    down = set()
    tracking_id = 0
    with open(path, "rb", buffering=0) as panel:
        while frame := panel.read(FRAME.size):
            now = touches(frame)
            for slot in down - now.keys():
                ui.write(e.EV_ABS, e.ABS_MT_SLOT, slot)
                ui.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
            for slot, (x, y) in now.items():
                ui.write(e.EV_ABS, e.ABS_MT_SLOT, slot)
                if slot not in down:
                    ui.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, tracking_id)
                    tracking_id = (tracking_id + 1) & 0xFFFF
                ui.write(e.EV_ABS, e.ABS_MT_POSITION_X, x)
                ui.write(e.EV_ABS, e.ABS_MT_POSITION_Y, y)
            # Single-touch emulation follows the lowest touching finger.
            if now:
                x, y = now[min(now)]
                ui.write(e.EV_ABS, e.ABS_X, x)
                ui.write(e.EV_ABS, e.ABS_Y, y)
            if bool(now) != bool(down):
                ui.write(e.EV_KEY, e.BTN_TOUCH, int(bool(now)))
            ui.syn()
            down = set(now)


if __name__ == "__main__":
    main(sys.argv[1])
