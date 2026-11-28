#!/usr/bin/env python3
"""Strip board-DTS nodes that reference labels the vanilla 6.16.9 tree lacks."""
import re, sys, pathlib

tree = pathlib.Path("linux-6.16.9/arch/arm64/boot/dts/qcom")
dts = pathlib.Path("raphael-616.dts")
src = dts.read_text()

# labels defined by the SoC/PMIC includes that the board file uses
labels = set()
for f in list(tree.glob("sm8150*.dtsi")) + list(tree.glob("pm8150*.dtsi")):
    labels |= set(re.findall(r'^\s*([a-zA-Z0-9_]+):', f.read_text(), re.M))

# drop the audio include we cannot satisfy
src = re.sub(r'^#include "sm8150-wcd9340\.dtsi"\n', '', src, flags=re.M)

def drop_block(text, label):
    m = re.search(r'&' + re.escape(label) + r'\s*\{', text)
    if not m:
        return text, False
    i, j, depth = m.start(), m.end(), 1
    while j < len(text) and depth:
        if text[j] == '{':
            depth += 1
        elif text[j] == '}':
            depth -= 1
        j += 1
    while j < len(text) and text[j] in ';\n\t ':
        j += 1
    return text[:i] + text[j:], True

refs = set(re.findall(r'&([a-zA-Z0-9_]+)\s*\{', src))
missing = sorted(r for r in refs if r not in labels)
print("missing labels:", missing)
for lab in missing:
    src, ok = drop_block(src, lab)
    print(" ", lab, "dropped" if ok else "NOT FOUND")

dts.write_text(src)
print("remaining &refs:", sorted(set(re.findall(r'&([a-zA-Z0-9_]+)', src)) - labels))
