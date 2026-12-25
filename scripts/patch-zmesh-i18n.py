#!/usr/bin/env python3
"""强制将 luci-app-zmesh 的界面文案中文化。

zmesh 自带 po/zh_Hans/zmesh.po（含 Plural-Forms 且 lmo 看似正常），
但部分固件/浏览器环境下前端翻译仍显示英文。这里在构建前：
1) 补全 po 中缺失的 2 条错误提示；
2) 把 JS 中所有 `_('English')` 字面量参数直接替换为 po 中的中文译文
   （仍保留 _() 调用，运行时无论 TR 词库是否加载都会显示中文）；
3) 把 menu.d 菜单标题直接替换为中文。
"""
import json
import pathlib
import re
import sys

base = pathlib.Path(sys.argv[1])

EXTRA_PO = {
    "Cannot reach node /ubus (HTTP 80): plug uplink into sub-router LAN port or allow HTTP/ubus on WAN": "无法连接节点 /ubus（HTTP 80）：请将上行网线插入子路由 LAN 口，或在 WAN 口允许 HTTP/ubus。",
    "ubus Unreachable": "ubus 不可达",
}


def po_unescape(raw):
    return re.sub(
        r"\\(.)",
        lambda m: {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}.get(m.group(1), m.group(1)),
        raw,
    )


def js_unescape(raw):
    return re.sub(
        r"\\(.)",
        lambda m: {"n": "\n", "t": "\t", "r": "\r", "'": "'", '"': '"', "`": "`", "\\": "\\"}.get(
            m.group(1), m.group(1)
        ),
        raw,
    )


def js_escape(s):
    return s.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n").replace("\r", "\\r")


def parse_po(text):
    entries = []
    cur_id = None
    cur_str = ""
    mode = None

    def finish():
        if cur_id is not None:
            entries.append((cur_id, cur_str))

    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("msgid "):
            finish()
            cur_id = po_unescape(line[len('msgid "'):-1])
            cur_str = ""
            mode = "id"
        elif line.startswith("msgstr "):
            cur_str = po_unescape(line[len('msgstr "'):-1])
            mode = "str"
        elif line.startswith('"') and cur_id is not None:
            val = po_unescape(line[1:-1])
            if mode == "id":
                cur_id += val
            else:
                cur_str += val
    finish()
    return entries


po_path = base / "po/zh_Hans/zmesh.po"
po_text = po_path.read_text(encoding="utf-8")
entries = parse_po(po_text)
trans = {k: v for k, v in entries if k and v}

# 补全缺失词条
missing_added = []
for msgid, msgstr in EXTRA_PO.items():
    if msgid not in trans:
        po_text = po_text.rstrip() + f'\n\nmsgid "{msgid}"\nmsgstr "{msgstr}"\n'
        trans[msgid] = msgstr
        missing_added.append(msgid)
if missing_added:
    po_path.write_text(po_text, encoding="utf-8")

# 确保 Plural-Forms 存在（防止 zte-oc 同类 lmo 解析失败问题）
if "Plural-Forms:" not in po_text and entries:
    po_text = po_text.replace(
        '"Language: zh_Hans\\n"\n',
        '"Language: zh_Hans\\n"\n"Plural-Forms: nplurals=1; plural=0;\\n"\n',
        1,
    )
    po_path.write_text(po_text, encoding="utf-8")

# JS 字面量 _('...') / _("...") / _(`...`) 直接替换为中文
lit_re = re.compile(r'''_\(\s*(['"`])((?:\\.|(?!\1).)*?)\1\s*\)''', re.S)
replaced_total = 0
files_changed = 0
for js_path in sorted((base / "htdocs").rglob("*.js")):
    s = js_path.read_text(encoding="utf-8")
    cnt = [0]

    def repl(m):
        quote, raw = m.group(1), m.group(2)
        if quote == "`" and "${" in raw:
            return m.group(0)
        key = js_unescape(raw)
        val = trans.get(key)
        if not val or val == key:
            return m.group(0)
        cnt[0] += 1
        return "_('" + js_escape(val) + "')"

    ns = lit_re.sub(repl, s)
    if cnt[0]:
        js_path.write_text(ns, encoding="utf-8")
        files_changed += 1
        replaced_total += cnt[0]

# 菜单标题直接中文化
menu_path = base / "root/usr/share/luci/menu.d/luci-app-zmesh.json"
menu_changed = 0
if menu_path.exists():
    menu = json.loads(menu_path.read_text(encoding="utf-8"))
    for node in menu.values():
        if isinstance(node, dict) and isinstance(node.get("title"), str):
            title = node["title"]
            if title in trans and trans[title] != title:
                node["title"] = trans[title]
                menu_changed += 1
    menu_path.write_text(json.dumps(menu, ensure_ascii=False, indent="\t") + "\n", encoding="utf-8")

print(
    f"patched luci-app-zmesh i18n ok: js_files={files_changed}, "
    f"js_strings={replaced_total}, menu_titles={menu_changed}, po_added={len(missing_added)}"
)
