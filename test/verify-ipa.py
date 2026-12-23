#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""解包校验 dist/AuroraOTA-unsigned.ipa：压缩包完整性、arm64 Mach-O、内嵌 JS 桥与关键 Info.plist 字段。"""
import hashlib
import os
import plistlib
import struct
import sys
import zipfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
IPA = os.path.join(ROOT, "dist", "AuroraOTA-unsigned.ipa")

raw = open(IPA, "rb").read()
z = zipfile.ZipFile(IPA)
ok = True


def check(name, cond, detail=""):
    global ok
    if not cond:
        ok = False
    print(("[ok]   " if cond else "[FAIL] ") + name + ((" | " + str(detail)) if detail else ""))


check("zip 完整性", z.testzip() is None, "%d bytes" % len(raw))
print("sha256:", hashlib.sha256(raw).hexdigest())
for info in z.infolist():
    print("   %9d  %s" % (info.file_size, info.filename))

b = z.read("Payload/AuroraOTA.app/AuroraOTA")
magic, cputype, cpusub, filetype = struct.unpack_from("<IiiI", b, 0)
check("Mach-O 64 位 arm64 可执行文件", magic == 0xFEEDFACF and cputype == 0x0100000C, "%d bytes" % len(b))

markers = [
    "WebBluetoothBridge",
    "BluetoothPickerViewController",
    "BluetoothDeviceCell",
    "auroraBLE",
    "Aurora Web Bluetooth shim",
    "window.__auroraBLE",
    "canSendWriteWithoutResponse",
    "peripheralIsReady",
    "retrievePeripherals",
    "requestDevice",
]
for m in markers:
    check("二进制含符号/字符串 %s" % m, m.encode("utf-8") in b)

js_probe = [
    "class AuroraBluetooth extends EventTarget",
    "Object.defineProperty(navigator, 'bluetooth'",
    "characteristicvaluechanged",
    "getPrimaryServices",
    "writeValueWithoutResponse",
    "getDevices",
]
for s in js_probe:
    check("二进制含内嵌 shim 片段 %s" % s, s.encode("utf-8") in b)

ui_probe = ["按信号强弱排序，点选要连接的设备", "只看匹配设备", "正在扫描蓝牙设备…", "未发现匹配的九号设备", "显示全部设备（", "重新扫描", "允许此网站以后与所选设备建立后台连接"]
for s in ui_probe:
    check("二进制含选择器文案 %s" % s, s.encode("utf-8") in b)

pl = plistlib.loads(z.read("Payload/AuroraOTA.app/Info.plist"))
for key in [
    "CFBundleIdentifier",
    "CFBundleDisplayName",
    "CFBundleShortVersionString",
    "CFBundleVersion",
    "MinimumOSVersion",
    "CFBundleIconFile",
    "NSBluetoothAlwaysUsageDescription",
    "UIFileSharingEnabled",
    "LSSupportsOpeningDocumentsInPlace",
]:
    print("   plist %-32s = %s" % (key, pl.get(key)))
check("版本 1.2.0 (3)", pl.get("CFBundleShortVersionString") == "1.2.0" and pl.get("CFBundleVersion") == "3")
check("蓝牙权限文案包含 Web Bluetooth", "Web Bluetooth" in str(pl.get("NSBluetoothAlwaysUsageDescription", "")))

png = z.read("Payload/AuroraOTA.app/AppIcon.png")
w, h = struct.unpack(">II", png[16:24])
check("AppIcon 1024x1024", (w, h) == (1024, 1024), "%dx%d" % (w, h))

print("\nRESULT:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
