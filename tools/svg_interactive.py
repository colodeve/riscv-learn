#!/usr/bin/env python3
"""把 Graphviz .dot 生成可交互的 HTML（点击节点/连线高亮关联项）。

用法:
    python3 tools/svg_interactive.py docs/diagrams/05_pipe_datapath.dot
    python3 tools/svg_interactive.py docs/diagrams          # 目录下所有 .dot
    python3 tools/svg_interactive.py -o out docs/diagrams   # 指定输出目录

为什么需要它：VS Code 内置的 SVG 预览把 svg 当图片渲染，不执行 <script>。
HTML 版本可以在浏览器 / VS Code Simple Browser / Live Preview 里打开并交互。

交互
    · 悬停节点：高亮该节点 + 相邻节点 + 相连的边（入边红、出边绿）
    · 点击节点/边：固定高亮；再次点击或按 Esc / 点击空白处取消
    · 悬停边：高亮该边及其两端节点
    · 搜索框：按节点名/标签过滤高亮
    · 右侧面板：列出当前选中对象的全部入边/出边及其标签
"""
import argparse
import html
import pathlib
import re
import shutil
import subprocess
import sys

DEFAULT_OUT = pathlib.Path("docs/diagrams/interactive")

HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>{title} — 交互图</title>
<style>
  * {{ box-sizing: border-box; }}
  body {{
    margin: 0; display: flex; height: 100vh; overflow: hidden;
    font-family: "Noto Sans CJK SC", "Microsoft YaHei", system-ui, sans-serif;
    background: #fbfcfe; color: #1c2430;
  }}
  #left {{ flex: 1 1 auto; display: flex; flex-direction: column; min-width: 0; }}
  #bar {{
    display: flex; gap: 10px; align-items: center; padding: 8px 12px;
    border-bottom: 1px solid #dde3ec; background: #f2f5fa; flex: 0 0 auto;
  }}
  #bar h1 {{ font-size: 13px; font-weight: 600; margin: 0 8px 0 0; white-space: nowrap; }}
  #q {{
    flex: 0 0 220px; padding: 4px 8px; font-size: 12px; border-radius: 5px;
    border: 1px solid #c3ccda; background: #fff; color: inherit;
  }}
  #bar button {{
    padding: 4px 10px; font-size: 12px; border-radius: 5px; cursor: pointer;
    border: 1px solid #c3ccda; background: #fff; color: inherit;
  }}
  #bar button:hover {{ background: #e8eef8; }}
  #hint {{ font-size: 11px; color: #6b7a8d; margin-left: auto; }}
  #stage {{ flex: 1 1 auto; overflow: auto; padding: 10px; }}
  #stage svg {{ width: calc(100% * var(--z, 1)); height: auto; display: block; }}
  #zlab {{ font-size: 11px; color: #6b7a8d; min-width: 38px; text-align: right; }}

  /* ---------- 高亮 / 变暗 ---------- */
  #stage.focus g.node, #stage.focus g.edge {{ transition: opacity .12s linear; }}
  /* 未选中：变浅 + 去色；选中：保持原色并加深描边 */
  #stage.focus g.node {{ opacity: .13; filter: grayscale(1); }}
  #stage.focus g.edge {{ opacity: .10; filter: grayscale(1); }}
  #stage.focus g.node.hl,
  #stage.focus g.node.hl-src,
  #stage.focus g.node.hl-dst,
  #stage.focus g.node.hl-match,
  #stage.focus g.edge.hl-out,
  #stage.focus g.edge.hl-in,
  #stage.focus g.edge.hl-one {{ opacity: 1; filter: none; }}

  #stage.focus g.node.hl ellipse, #stage.focus g.node.hl polygon, #stage.focus g.node.hl path {{
    stroke: #0b3d91 !important; stroke-width: 3px !important;
    fill: #cfe0ff !important;
  }}
  #stage.focus g.node.hl-src ellipse, #stage.focus g.node.hl-src polygon,
  #stage.focus g.node.hl-src path {{
    stroke: #147d3f !important; stroke-width: 2.2px !important;
  }}
  #stage.focus g.node.hl-dst ellipse, #stage.focus g.node.hl-dst polygon,
  #stage.focus g.node.hl-dst path {{
    stroke: #b3261e !important; stroke-width: 2.2px !important;
  }}
  #stage.focus g.edge.hl-out path {{ stroke: #147d3f !important; stroke-width: 2.6px !important; }}
  #stage.focus g.edge.hl-out polygon {{ fill: #147d3f !important; stroke: #147d3f !important; }}
  #stage.focus g.edge.hl-in path {{ stroke: #b3261e !important; stroke-width: 2.6px !important; }}
  #stage.focus g.edge.hl-in polygon {{ fill: #b3261e !important; stroke: #b3261e !important; }}
  #stage.focus g.edge.hl-one path {{ stroke: #0b3d91 !important; stroke-width: 3.6px !important; }}
  #stage.focus g.edge.hl-one polygon {{ fill: #0b3d91 !important; stroke: #0b3d91 !important; }}
  #stage.focus g.edge.hl-out text, #stage.focus g.edge.hl-in text,
  #stage.focus g.edge.hl-one text {{ font-weight: 700; }}

  g.node, g.edge {{ cursor: pointer; }}
  g.node:hover, g.edge:hover {{ filter: brightness(0.97); }}
  /* 细线难以点中：给每条边叠一条透明加粗的命中路径 */
  g.edge .hit {{ stroke: transparent; stroke-width: 16; fill: none; pointer-events: stroke; cursor: pointer; }}

  /* ---------- 右侧面板 ---------- */
  #side {{
    flex: 0 0 300px; border-left: 1px solid #dde3ec; background: #f7f9fc;
    padding: 12px; overflow: auto; font-size: 12px; line-height: 1.6;
  }}
  #side h2 {{ font-size: 13px; margin: 0 0 8px; }}
  #side .node-name {{ font-weight: 700; color: #1f6feb; word-break: break-all; }}
  #side .grp {{ margin: 10px 0 0; }}
  #side .grp-title {{ font-weight: 600; margin-bottom: 4px; }}
  #side .out {{ color: #147d3f; }}
  #side .in  {{ color: #b3261e; }}
  #side ul {{ margin: 0; padding-left: 16px; }}
  #side li {{ margin: 2px 0; }}
  #side .lbl {{ color: #6b7a8d; }}
  #side .ph {{ color: #7b8798; }}
  #side .legend {{ margin-top: 14px; font-size: 11px; color: #6b7a8d; }}
  #side .sw {{ display: inline-block; width: 18px; height: 3px; vertical-align: middle;
               margin-right: 6px; border-radius: 2px; }}
</style>
</head>
<body>
<div id="left">
  <div id="bar">
    <h1>{title}</h1>
    <input id="q" placeholder="搜索节点…">
    <button id="reset">重置 (Esc)</button>
    <button id="zoomout" title="缩小">−</button>
    <span id="zlab">100%</span>
    <button id="zoomin" title="放大">＋</button>
    <button id="fit">适应宽度</button>
    <button id="actual" title="按原始像素显示">1:1</button>
    <span id="hint">点击节点或连线高亮，点击空白处取消</span>
  </div>
  <div id="stage">{svg}</div>
</div>
<div id="side">
  <h2>关联关系</h2>
  <div id="panel"><span class="ph">点击图中节点或连线</span></div>
  <div class="legend">
    <div><span class="sw" style="background:#1f6feb"></span>选中对象</div>
    <div><span class="sw" style="background:#147d3f"></span>出边 / 数据流向下游</div>
    <div><span class="sw" style="background:#b3261e"></span>入边 / 数据流来自上游</div>
    <div>Esc 或点击空白处取消固定</div>
  </div>
</div>
<script>
(function () {{
  const stage = document.getElementById('stage');
  const svg = stage.querySelector('svg');
  const panel = document.getElementById('panel');
  const q = document.getElementById('q');

  if (!svg) {{ panel.textContent = '没有找到 svg'; return; }}
  svg.removeAttribute('width');
  svg.removeAttribute('height');
  svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');

  const nodes = Array.from(svg.querySelectorAll('g.node'));
  const edges = Array.from(svg.querySelectorAll('g.edge'));
  const byId = new Map();
  nodes.forEach(function (g) {{
    const t = g.querySelector('title');
    if (t) byId.set(t.textContent.trim(), g);
  }});

  const GRAPH_EDGES = [];
  edges.forEach(function (g) {{
    const t = g.querySelector('title');
    if (!t) return;
    const raw = t.textContent.trim();
    const i = raw.indexOf('-');
    // 图节点 id 里不会有 '-', 但 title 形如 "a->b"；用 '->' 分割
    const k = raw.lastIndexOf('>');
    if (k < 0) return;
    const src = raw.slice(0, k - 1).replace(/-+$/, '');
    const dst = raw.slice(k + 1);
    const lblEl = g.querySelector('text');
    GRAPH_EDGES.push({{ g: g, src: src, dst: dst, label: lblEl ? lblEl.textContent.trim() : '' }});
  }});

  const outMap = new Map();   // node -> [edge]
  const inMap = new Map();
  GRAPH_EDGES.forEach(function (e) {{
    if (!outMap.has(e.src)) outMap.set(e.src, []);
    if (!inMap.has(e.dst)) inMap.set(e.dst, []);
    outMap.get(e.src).push(e);
    inMap.get(e.dst).push(e);
  }});

  let pinned = null;   // {{kind:'node'|'edge', key}}

  function clearMarks() {{
    nodes.forEach(function (g) {{
      g.classList.remove('hl', 'hl-src', 'hl-dst', 'hl-match');
    }});
    edges.forEach(function (g) {{ g.classList.remove('hl-out', 'hl-in', 'hl-one'); }});
  }}

  function showNode(id) {{
    clearMarks();
    stage.classList.add('focus');
    const g = byId.get(id);
    if (g) g.classList.add('hl');
    const outs = outMap.get(id) || [];
    const ins = inMap.get(id) || [];
    outs.forEach(function (e) {{
      e.g.classList.add('hl-out');
      const d = byId.get(e.dst); if (d) d.classList.add('hl-dst');
    }});
    ins.forEach(function (e) {{
      e.g.classList.add('hl-in');
      const s = byId.get(e.src); if (s) s.classList.add('hl-src');
    }});
    renderNodePanel(id, ins, outs);
  }}

  function showEdge(e) {{
    clearMarks();
    stage.classList.add('focus');
    e.g.classList.add('hl-one');
    const s = byId.get(e.src); if (s) s.classList.add('hl-src');
    const d = byId.get(e.dst); if (d) d.classList.add('hl-dst');
    renderEdgePanel(e);
  }}

  function esc(s) {{
    return String(s).replace(/[&<>"]/g, function (c) {{
      return {{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}}[c];
    }});
  }}

  function li(e, other, arrow) {{
    const lbl = e.label ? ' <span class="lbl">[' + esc(e.label) + ']</span>' : '';
    return '<li>' + arrow + ' ' + esc(other) + lbl + '</li>';
  }}

  function renderNodePanel(id, ins, outs) {{
    let h = '<div class="node-name">' + esc(id) + '</div>';
    h += '<div class="grp"><div class="grp-title out">出边 (' + outs.length + ')</div>';
    h += outs.length ? '<ul>' + outs.map(function (e) {{ return li(e, e.dst, '→'); }}).join('') + '</ul>'
                    : '<span class="ph">无</span>';
    h += '</div><div class="grp"><div class="grp-title in">入边 (' + ins.length + ')</div>';
    h += ins.length ? '<ul>' + ins.map(function (e) {{ return li(e, e.src, '←'); }}).join('') + '</ul>'
                   : '<span class="ph">无</span>';
    h += '</div>';
    panel.innerHTML = h;
  }}

  function renderEdgePanel(e) {{
    let h = '<div class="node-name">' + esc(e.src) + ' → ' + esc(e.dst) + '</div>';
    if (e.label) h += '<div class="grp"><span class="lbl">边标签：</span>' + esc(e.label) + '</div>';
    h += '<div class="grp"><div class="grp-title">两端节点</div><ul>' +
         '<li class="out">源 ↑ ' + esc(e.src) + '</li>' +
         '<li class="in">目标 ↓ ' + esc(e.dst) + '</li></ul></div>';
    panel.innerHTML = h;
  }}

  function reset() {{
    pinned = null;
    stage.classList.remove('focus');
    clearMarks();
    panel.innerHTML = '<span class="ph">点击图中节点或连线</span>';
  }}

  nodes.forEach(function (g) {{
    const t = g.querySelector('title');
    if (!t) return;
    const id = t.textContent.trim();
    g.addEventListener('mouseenter', function () {{ if (!pinned) showNode(id); }});
    g.addEventListener('click', function (ev) {{
      ev.stopPropagation();
      if (pinned && pinned.kind === 'node' && pinned.key === id) {{ reset(); return; }}
      pinned = {{ kind: 'node', key: id }};
      showNode(id);
    }});
  }});

  GRAPH_EDGES.forEach(function (e) {{
    // 透明加粗命中层，方便点中很细的连线
    const p = e.g.querySelector('path');
    if (p) {{
      const hit = p.cloneNode(false);
      hit.setAttribute('class', 'hit');
      hit.removeAttribute('stroke-dasharray');
      e.g.insertBefore(hit, e.g.firstChild);
    }}
    e.g.addEventListener('mouseenter', function () {{ if (!pinned) showEdge(e); }});
    e.g.addEventListener('click', function (ev) {{
      ev.stopPropagation();
      if (pinned && pinned.kind === 'edge' && pinned.key === e.g.id) {{ reset(); return; }}
      pinned = {{ kind: 'edge', key: e.g.id }};
      showEdge(e);
    }});
  }});

  document.addEventListener('keydown', function (ev) {{
    if (ev.key === 'Escape') reset();
  }});
  stage.addEventListener('click', function () {{ reset(); }});
  document.getElementById('reset').addEventListener('click', reset);

  // 搜索：高亮名字包含关键词的节点
  q.addEventListener('input', function () {{
    const k = q.value.trim().toLowerCase();
    if (!k) {{ reset(); return; }}
    pinned = null;
    stage.classList.add('focus');
    clearMarks();
    let n = 0;
    nodes.forEach(function (g) {{
      const t = g.querySelector('title');
      if (!t) return;
      const id = t.textContent.trim();
      if (id.toLowerCase().indexOf(k) >= 0) {{ g.classList.add('hl', 'hl-match'); n++; }}
    }});
    panel.innerHTML = '<div class="grp-title">匹配 “' + esc(q.value) + '”</div>' +
                      (n ? '<div>' + n + ' 个节点</div>' : '<span class="ph">无匹配</span>');
  }});

  // 缩放
  let zoom = 1;
  function applyZoom() {{
    zoom = Math.min(4, Math.max(0.3, zoom));
    stage.style.setProperty('--z', zoom);
    document.getElementById('zlab').textContent = Math.round(zoom * 100) + '%';
  }}
  document.getElementById('zoomin').addEventListener('click', function () {{ zoom += 0.2; applyZoom(); }});
  document.getElementById('zoomout').addEventListener('click', function () {{ zoom -= 0.2; applyZoom(); }});
  document.getElementById('fit').addEventListener('click', function () {{ zoom = 1; applyZoom(); stage.scrollTo(0, 0); }});
  document.getElementById('actual').addEventListener('click', function () {{
    // 让 svg 按 1 个用户单位 ≈ 1 px 显示，文字最清晰
    const vb = svg.viewBox && svg.viewBox.baseVal;
    const w = vb && vb.width ? vb.width : svg.getBoundingClientRect().width;
    const sw = stage.clientWidth - 20;
    if (w && sw > 0) {{ zoom = w / sw; applyZoom(); }}
  }});
  // Ctrl + 滚轮缩放
  stage.addEventListener('wheel', function (ev) {{
    if (!ev.ctrlKey) return;
    ev.preventDefault();
    zoom += ev.deltaY < 0 ? 0.1 : -0.1;
    applyZoom();
  }}, {{ passive: false }});
  applyZoom();
}})();
</script>
</body>
</html>
"""


def render_svg(dot: pathlib.Path) -> str:
    if not shutil.which("dot"):
        raise SystemExit("找不到 graphviz 的 dot 命令")
    r = subprocess.run(["dot", "-Tsvg", str(dot)], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"dot 渲染失败 {dot}:\n{r.stderr}")
    svg = r.stdout
    svg = re.sub(r"<\?xml[^>]*\?>\s*", "", svg)
    svg = re.sub(r"<!DOCTYPE[^>]*>\s*", "", svg, flags=re.S)
    # 去掉固定宽高，交给 viewBox 自适应
    svg = re.sub(r'(<svg[^>]*?)\swidth="[^"]*"', r"\1", svg, count=1)
    svg = re.sub(r'(<svg[^>]*?)\sheight="[^"]*"', r"\1", svg, count=1)
    return svg


def title_of(dot: pathlib.Path) -> str:
    text = dot.read_text(encoding="utf-8")
    m = re.search(r'label=\s*<\s*<B>(.*?)</B>', text, flags=re.S)
    if m:
        t = re.sub(r"<[^>]+>", "", m.group(1))
        return html.unescape(t.replace("\\n", " ")).strip()
    m = re.search(r'label="([^"]+)"', text)
    return m.group(1) if m else dot.stem


def build(dot: pathlib.Path, out_dir: pathlib.Path) -> pathlib.Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    page = HTML.format(title=html.escape(title_of(dot)), svg=render_svg(dot))
    dst = out_dir / (dot.stem + ".html")
    dst.write_text(page, encoding="utf-8")
    return dst


def write_index(dots, out_dir: pathlib.Path) -> pathlib.Path:
    items = []
    for d in dots:
        page = d.stem + ".html"
        items.append(f'<li><a href="{page}">{html.escape(title_of(d))}</a>'
                     f' <span class="p">{page}</span></li>')
    body = "\n".join(items)
    idx = f"""<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><title>交互式结构图</title>
<style>
 body{{font-family:"Noto Sans CJK SC",system-ui,sans-serif;margin:32px;line-height:1.9;color:#1c2430}}
 h1{{font-size:18px}} a{{color:#1f6feb;text-decoration:none}} a:hover{{text-decoration:underline}}
 .p{{color:#8b97a7;font-size:12px;font-family:monospace}}
 ul{{padding-left:20px}}
 code{{background:#eef2f8;padding:1px 5px;border-radius:4px}}
</style></head><body>
<h1>交互式结构图</h1>
<p>点击图中的节点或连线可高亮关联项。在 VS Code 里用 <code>Simple Browser</code>
或 Live Preview 打开；内置 SVG 预览不执行脚本。</p>
<ul>
{body}
</ul>
<p><code>make interactive</code> 重新生成。</p>
</body></html>
"""
    dst = out_dir / "index.html"
    dst.write_text(idx, encoding="utf-8")
    return dst


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+")
    ap.add_argument("-o", "--out", default=str(DEFAULT_OUT))
    args = ap.parse_args()

    out_dir = pathlib.Path(args.out)
    dots = []
    for p in map(pathlib.Path, args.paths):
        if p.is_dir():
            dots += sorted(p.glob("*.dot"))
        elif p.suffix == ".dot":
            dots.append(p)
        else:
            raise SystemExit(f"不支持: {p}")
    dots = [d for d in dots if not d.name.startswith("ref_")] or dots
    if not dots:
        raise SystemExit("没有找到 .dot")

    for d in dots:
        dst = build(d, out_dir)
        print(f"{d} -> {dst}")
    print(f"{write_index(dots, out_dir)}")


if __name__ == "__main__":
    main()
