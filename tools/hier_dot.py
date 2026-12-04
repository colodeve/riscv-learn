#!/usr/bin/env python3
"""从 yosys JSON 提取模块实例层次，生成 graphviz DOT。"""
import json
import sys

data = json.load(open(sys.argv[1]))
mods = data["modules"]
out = []
out.append("digraph hier {")
out.append('  rankdir=LR; splines=ortho; nodesep=0.35; ranksep=0.8;')
out.append('  node [shape=box, style="rounded,filled", fillcolor="#eef3ff", fontname="monospace", fontsize=11];')
out.append('  edge [arrowhead=none, color="#7a8ba6"];')

# 每个模块一个节点；实例层次用 subgraph cluster 表达
def pretty(mod_name):
    attrs = mods.get(mod_name, {}).get("attributes", {})
    return attrs.get("hdlname", mod_name)


def walk(mod_name, path, depth):
    key = path
    label = pretty(mod_name) if depth == 0 else f"{path.split('/')[-1]} : {pretty(mod_name)}"
    out.append(f'  "{key}" [label="{label}", fillcolor="{"#ffd9a0" if depth == 0 else "#eef3ff"}"];')
    cells = mods.get(mod_name, {}).get("cells", {})
    for cname, c in sorted(cells.items()):
        if c.get("hide") == 1:
            continue
        if c["type"] not in mods:      # 跳过 $add / $mux 之类内部原语
            continue
        child = f"{key}/{cname}"
        walk(c["type"], child, depth + 1)
        out.append(f'  "{key}" -> "{child}";')

walk("soc_top", "soc_top", 0)
out.append("}")
open(sys.argv[2], "w").write("\n".join(out) + "\n")
print(f"{sys.argv[2]}: {len(out)} lines")
