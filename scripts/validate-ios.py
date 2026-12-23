"""iOS 工程静态检查（Windows 上无 Xcode 时的本地校验）
1) Info.plist 可解析、必需权限键齐全
2) Assets Contents.json 均为合法 JSON、图标尺寸 1024
3) 每个 Swift 文件括号 / 中括号 / 花括号平衡（忽略注释与字符串）
4) project.yml 关键字段与 workflow 存在
"""
import glob
import json
import os
import plistlib
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
IOS = os.path.join(ROOT, "ios")
ok = True


def fail(msg):
    global ok
    ok = False
    print("[FAIL]", msg)


def strip_swift(src):
    out = []
    i = 0
    n = len(src)
    state = "code"
    depth = 0
    while i < n:
        c = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if state == "code":
            if c == "/" and nxt == "/":
                state = "line"
                i += 2
                continue
            if c == "/" and nxt == "*":
                state = "block"
                depth = 1
                i += 2
                continue
            if src[i:i + 3] == '"""':
                state = "multi"
                i += 3
                continue
            if c == '"':
                state = "str"
                i += 1
                continue
            out.append(c)
            i += 1
        elif state == "line":
            if c == "\n":
                state = "code"
                out.append("\n")
            i += 1
        elif state == "block":
            if c == "/" and nxt == "*":
                depth += 1
                i += 2
                continue
            if c == "*" and nxt == "/":
                depth -= 1
                i += 2
                if depth == 0:
                    state = "code"
                continue
            if c == "\n":
                out.append("\n")
            i += 1
        elif state == "str":
            if c == "\\":
                i += 2
                continue
            if c == '"':
                state = "code"
            if c == "\n":
                out.append("\n")
            i += 1
        elif state == "multi":
            if c == "\\":
                i += 2
                continue
            if src[i:i + 3] == '"""':
                state = "code"
                i += 3
                continue
            if c == "\n":
                out.append("\n")
            i += 1
    return "".join(out)


pairs = {"(": ")", "[": "]", "{": "}"}

# 1) Info.plist
plist_path = os.path.join(IOS, "AuroraOTA", "Info.plist")
with open(plist_path, "rb") as fh:
    pl = plistlib.load(fh)
required = [
    "NSLocalNetworkUsageDescription",
    "NSBluetoothAlwaysUsageDescription",
    "NSCameraUsageDescription",
    "NSMicrophoneUsageDescription",
    "NSAppTransportSecurity",
    "UILaunchScreen",
]
missing = [k for k in required if k not in pl]
if missing:
    fail("Info.plist 缺少键: %s" % missing)
else:
    print("[ok] Info.plist keys=%d, ATS=%s" % (len(pl), pl["NSAppTransportSecurity"]))

# 2) Assets JSON
for path in sorted(glob.glob(os.path.join(IOS, "AuroraOTA", "Assets.xcassets", "**", "Contents.json"), recursive=True)):
    try:
        json.load(open(path, encoding="utf-8"))
        print("[ok] json %s" % os.path.relpath(path, ROOT))
    except Exception as exc:  # noqa
        fail("JSON 解析失败 %s: %s" % (path, exc))

icon = os.path.join(IOS, "AuroraOTA", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
with open(icon, "rb") as fh:
    head = fh.read(26)
w = int.from_bytes(head[16:20], "big")
h = int.from_bytes(head[20:24], "big")
ctype = head[25]
if (w, h) != (1024, 1024) or ctype != 2:
    fail("AppIcon 应为 1024x1024 RGB，实际 %dx%d colorType=%d" % (w, h, ctype))
else:
    print("[ok] AppIcon 1024x1024 RGB, %d bytes" % os.path.getsize(icon))

# 3) Swift 括号平衡
swift_files = sorted(glob.glob(os.path.join(IOS, "AuroraOTA", "*.swift")))
if not swift_files:
    fail("未找到 Swift 源文件")
for path in swift_files:
    src = open(path, encoding="utf-8").read()
    code = strip_swift(src)
    stack = []
    line = 1
    err = ""
    for ch in code:
        if ch == "\n":
            line += 1
        elif ch in "([{":
            stack.append((ch, line))
        elif ch in ")]}":
            if not stack or pairs[stack[-1][0]] != ch:
                err = "第 %d 行多余的 %s" % (line, ch)
                break
            stack.pop()
    if err:
        fail("%s: %s" % (os.path.basename(path), err))
    elif stack:
        fail("%s: 未闭合 %s（第 %d 行）" % (os.path.basename(path), stack[-1], stack[-1][1]))
    else:
        print("[ok] swift %-24s %4d 行" % (os.path.basename(path), src.count("\n") + 1))

# 4) 关键工程文件
for rel in ["ios/project.yml", ".github/workflows/ios-ipa.yml", "ios/build-ipa.sh"]:
    p = os.path.join(ROOT, rel)
    if os.path.isfile(p) and os.path.getsize(p) > 0:
        print("[ok] %s (%d bytes)" % (rel, os.path.getsize(p)))
    else:
        fail("缺少 %s" % rel)

print("\nRESULT:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
