#!/usr/bin/env python3
"""修复 luci-app-zte-oc 中文界面失效并补全中文词条。

根本原因：zwrt 上游 package/zte/luci-app-zte-oc/po/zh_Hans/zte-oc.po 缺少
Plural-Forms 头部，po2lmo 生成的 zte-oc.zh-cn.lmo 没有开头的 plural 规则字符串，
LuCI 的 load_catalog 解析该 lmo 失败，导致整个 NPU OC 翻译词库不生效。
"""
import pathlib
import sys

base = pathlib.Path(sys.argv[1])

po_path = base / "po/zh_Hans/zte-oc.po"
s = po_path.read_text(encoding="utf-8")
if "Plural-Forms:" not in s:
    old = '"Language: zh_Hans\\n"\n'
    new = (
        '"Language: zh_Hans\\n"\n'
        '"MIME-Version: 1.0\\n"\n'
        '"Content-Transfer-Encoding: 8bit\\n"\n'
        '"Plural-Forms: nplurals=1; plural=0;\\n"\n'
    )
    assert old in s, "po header Language line not found"
    s = s.replace(old, new, 1)

extra = {
    "Failed to confirm configuration.": "确认配置失败。",
    "Frequency apply failed.": "频率应用失败。",
    "Kernel OC sysfs interface (/sys/bus/platform/devices/10e10000.clock-controller/oc_status) is not present on this device or SoC.": "当前设备或 SoC 不存在内核超频 sysfs 接口（/sys/bus/platform/devices/10e10000.clock-controller/oc_status）。",
    "RPC failed (router may have rolled back or rebooted): ": "RPC 调用失败（路由器可能已回退或重启）：",
}
for msgid, msgstr in extra.items():
    if f'msgid "{msgid}"' not in s:
        s = s.rstrip() + f'\n\nmsgid "{msgid}"\nmsgstr "{msgstr}"\n'
po_path.write_text(s, encoding="utf-8")

js_path = base / "htdocs/luci-static/resources/view/system/zte-oc.js"
s = js_path.read_text(encoding="utf-8")
js_repl = [
    ("' · SQM ON'", "' · SQM 开'"),
    ("' · SQM OFF'", "' · SQM 关'"),
    ("' div='", "' 分频='"),
    ("' (max 881 mV)'", "'（上限 881 mV）'"),
    ("'NPU PPU: '", "'NPU PPU：'"),
    ("' · SE/TM: '", "' · SE/TM：'"),
    ("'CCI Bus: '", "'CCI 总线：'"),
    ("' (mux='", "'（mux='"),
    ("'NPPT / WOE1: '", "'NPPT / WOE1：'"),
    ("'SQM / PLCR: '", "'SQM / PLCR：'"),
    ("' bps/tok · Temp: '", "' bps/tok · 温度：'"),
]
for a, b in js_repl:
    assert a in s, f"JS snippet not found: {a!r}"
    s = s.replace(a, b)
js_path.write_text(s, encoding="utf-8")

uc_path = base / "root/usr/share/rpcd/ucode/luci.zte-oc"
s = uc_path.read_text(encoding="utf-8")
uc_repl = [
    ("'Invalid NPU frequency (allowed: 688, 750, 800, 900, 1000, 1100, 1200 MHz)'", "'无效的 NPU 频率（可选：688/750/800/900/1000/1100/1200 MHz）'"),
    ("'Invalid CCI mode (allowed: auto, 500, 400, sync, half)'", "'无效的 CCI 模式（可选：auto/500/400/sync/half）'"),
    ("'Invalid NPPT/WOE1 frequency (allowed: 416, 500, 625 MHz)'", "'无效的 NPPT/WOE1 频率（可选：416/500/625 MHz）'"),
    ("'CCI sync mode (pll/2) is blocked above 800 MHz (ZX279133 CCI physical ceiling is 812.5 MHz)'", "'CCI 同步模式 (pll/2) 在 NPU 超过 800 MHz 时被禁止（ZX279133 CCI 物理上限为 812.5 MHz）'"),
    ("'CCI half mode (pll/4) is only available at NPU >= 1000 MHz'", "'CCI 半频模式 (pll/4) 仅在 NPU >= 1000 MHz 时可用'"),
    ("'ZX279133 OC sysfs interface not available on this device'", "'当前设备不存在 ZX279133 超频 sysfs 接口'"),
    ("'Failed to arm automatic rollback timer'", "'启动自动回退定时器失败'"),
    ("'Kernel rejected frequency transition (code '", "'内核拒绝此次频率切换（错误码 '"),
]
for a, b in uc_repl:
    assert a in s, f"ucode snippet not found: {a!r}"
    s = s.replace(a, b)
uc_path.write_text(s, encoding="utf-8")
print("patched luci-app-zte-oc i18n ok")
