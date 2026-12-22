# Hardware

The box: 188 × 57 × 100 mm, 3D printed, with a Raspberry Pi inside.

## Files

| | |
|---|---|
| [`nightstand.stl`](nightstand.stl) | the whole box, to turn around here on GitHub |
| [`nightstand.step`](nightstand.step) | the whole box for any CAD program |
| [`print.3mf`](print.3mf) | the printed parts for a 3D printer: about 190 g of PETG, plus supports for the case |
| [`lens.dxf`](lens.dxf) | the outline of the smoked lens for a laser cutter |
| [`source/`](source) | the design itself, as text |

The design is changed in [3D Builds](https://claude.ai/artifact/Y3HrN4w3PQLRxAd6LZ8ZeL). `source/` is a
copy of its files, and the other files are exported from it: replace them all after a change.

## Parts

| | |
|---|---|
| Computer | Raspberry Pi Zero 2 W |
| Display | 256 × 48 fluorescent display with a GP1294AI and its driver board, about 150 × 40 mm |
| Sound | PCM5102A board with a 3.5 mm jack |
| Knob | printed, on a Bourns PEC11R-4215F-S0024 encoder |
| Power | USB-C socket, 5 V |
| Lens | smoked acrylic, 145 × 39 × 3 mm |
| Weight | steel, 52 × 60 × 40 mm, about 1 kg: it keeps the box in place when the knob is pushed |

Buy and measure the display and the sound board before printing the case or cutting the lens. Their
sizes in the design come from shops and drawings, not from the real parts.
