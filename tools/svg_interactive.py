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
  html, body {{ height: 100%; }}
  body {{
    margin: 0; display: flex; height: 100vh; overflow: hidden;
    font-family: "Noto Sans CJK SC", "Microsoft YaHei", system-ui, sans-serif;
    background: #fbfcfe; color: #1c2430;
  }}

  /* ---------- 画布 ---------- */
  #stage {{ flex: 1 1 auto; overflow: auto; padding: 8px; min-width: 0; }}
  #stage svg {{ width: calc(100% * var(--z, 1)); height: auto; display: block; }}

  /* ---------- 可折叠侧栏 ---------- */
  #side {{
    flex: 0 0 300px; width: 300px; overflow: auto; padding: 12px;
    border-left: 1px solid #dde3ec; background: #f7f9fc; font-size: 12px; line-height: 1.6;
    transition: flex-basis .18s ease, width .18s ease, padding .18s ease;
  }}
  body.side-closed #side {{
    flex-basis: 0; width: 0; padding: 0; border-left: none; overflow: hidden;
  }}
  #side h2 {{ font-size: 13px; margin: 0 0 6px; }}
  #side h3 {{ font-size: 12px; margin: 0 0 6px; color: #465568; }}
  #side .sec + .sec {{ margin-top: 14px; padding-top: 12px; border-top: 1px dashed #dde3ec; }}
  #side .row {{ display: flex; gap: 6px; align-items: center; margin-top: 6px; }}
  #side .row > button {{ flex: 0 0 auto; }}
  #q {{
    width: 100%; padding: 4px 8px; font-size: 12px; border-radius: 5px;
    border: 1px solid #c3ccda; background: #fff; color: inherit;
  }}
  #side button {{
    padding: 4px 9px; font-size: 12px; border-radius: 5px; cursor: pointer;
    border: 1px solid #c3ccda; background: #fff; color: inherit;
  }}
  #side button:hover {{ background: #e8eef8; }}
  #zlab {{ font-size: 11px; color: #6b7a8d; min-width: 36px; text-align: center; }}

  #panel .node-name {{ font-weight: 700; color: #0b3d91; word-break: break-all; }}
  #panel .grp {{ margin: 8px 0 0; }}
  #panel .grp-title {{ font-weight: 600; margin-bottom: 3px; }}
  #panel .out {{ color: #147d3f; }}
  #panel .in  {{ color: #b3261e; }}
  #panel ul {{ margin: 0; padding-left: 16px; }}
  #panel li {{ margin: 2px 0; }}
  #panel .lbl {{ color: #6b7a8d; }}
  #panel .ph {{ color: #7b8798; }}
  .legend {{ font-size: 11px; color: #6b7a8d; }}
  .legend .sw {{ display: inline-block; width: 18px; height: 3px; vertical-align: middle;
                 margin-right: 6px; border-radius: 2px; }}

  /* ---------- 折叠开关（贴右侧边缘） ---------- */
  #toggle {{
    position: fixed; right: 300px; top: 50%; transform: translateY(-50%);
    width: 20px; height: 64px; padding: 0; cursor: pointer;
    border: 1px solid #c3ccda; border-right: none; border-radius: 6px 0 0 6px;
    background: #eef3fb; color: #465568; font-size: 11px; line-height: 1;
    transition: right .18s ease; z-index: 10;
  }}
  body.side-closed #toggle {{ right: 0; border-radius: 6px 0 0 6px; }}
  #toggle:hover {{ background: #dfe9f8; }}

  /* ---------- 选中：深色；未选中：变浅去色 ---------- */
  g.node, g.edge {{ cursor: pointer; }}
  g.edge .hit {{ stroke: transparent; stroke-width: 16; fill: none;
                 pointer-events: stroke; cursor: pointer; }}

  #stage.focus g.node {{ opacity: .13; filter: grayscale(1); }}
  #stage.focus g.edge {{ opacity: .10; filter: grayscale(1); }}
  #stage.focus g.node.hl,
  #stage.focus g.node.hl-src,
  #stage.focus g.node.hl-dst,
  #stage.focus g.node.hl-match,
  #stage.focus g.edge.hl-out,
  #stage.focus g.edge.hl-in,
  #stage.focus g.edge.hl-one {{ opacity: 1; filter: none; }}

  #stage.focus g.node.hl ellipse, #stage.focus g.node.hl polygon,
  #stage.focus g.node.hl path {{
    stroke: #0b3d91 !important; stroke-width: 3px !important; fill: #cfe0ff !important;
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
</style>
</head>
<body class="side-open">
<div id="stage">{svg}</div>

<aside id="side">
  <div class="sec">
    <h2>关联关系</h2>
    <div id="panel"><span class="ph">点击图中节点或连线</span></div>
  </div>

  <div class="sec">
    <h3>查找 / 缩放</h3>
    <input id="q" placeholder="搜索节点名…">
    <div class="row">
      <button id="zoomout" title="缩小">−</button>
      <span id="zlab">100%</span>
      <button id="zoomin" title="放大">＋</button>
    </div>
    <div class="row">
      <button id="fit">适应宽度</button>
      <button id="actual" title="按原始像素显示">1:1</button>
      <button id="reset">重置</button>
    </div>
  </div>

  <div class="sec legend">
    <div><span class="sw" style="background:#0b3d91"></span>选中对象（深色）</div>
    <div><span class="sw" style="background:#147d3f"></span>出边（指向下游）</div>
    <div><span class="sw" style="background:#b3261e"></span>入边（来自上游）</div>
    <div style="margin-top:6px">只响应点击：选中后鼠标移开不会变；点空白或按 Esc 取消。</div>
  </div>
</aside>

<button id="toggle" title="展开 / 收起侧栏">›</button>

<script>
(function () {{
  const stage = document.getElementById('stage');
  const svg = stage.querySelector('svg');
  const panel = document.getElementById('panel');
  const q = document.getElementById('q');
  const body = document.body;

  if (!svg) {{ panel.textContent = '没有找到 svg'; return; }}
  svg.removeAttribute('width');
  svg.removeAttribute('height');
  svg.setAttribute('preserveAspectRatio', 'xMidYMid meet');

  const nodes = Array.from(svg.querySelectorAll('g.node'));
  const edgeGroups = Array.from(svg.querySelectorAll('g.edge'));
  const byId = new Map();
  nodes.forEach(function (g) {{
    const t = g.querySelector('title');
    if (t) byId.set(t.textContent.trim(), g);
  }});

  const GRAPH_EDGES = [];
  edgeGroups.forEach(function (g) {{
    const t = g.querySelector('title');
    if (!t) return;
    const raw = t.textContent.trim();
    const k = raw.lastIndexOf('>');
    if (k < 0) return;
    const src = raw.slice(0, k - 1).replace(/-+$/, '');
    const dst = raw.slice(k + 1);
    const lblEl = g.querySelector('text');
    GRAPH_EDGES.push({{ g: g, src: src, dst: dst, label: lblEl ? lblEl.textContent.trim() : '' }});
    // 透明加粗命中层，方便点中很细的连线
    const p = g.querySelector('path');
    if (p) {{
      const hit = p.cloneNode(false);
      hit.setAttribute('class', 'hit');
      hit.removeAttribute('stroke-dasharray');
      g.insertBefore(hit, g.firstChild);
    }}
  }});

  const outMap = new Map();
  const inMap = new Map();
  GRAPH_EDGES.forEach(function (e) {{
    if (!outMap.has(e.src)) outMap.set(e.src, []);
    if (!inMap.has(e.dst)) inMap.set(e.dst, []);
    outMap.get(e.src).push(e);
    inMap.get(e.dst).push(e);
  }});

  let selected = null;   // {{kind:'node'|'edge', key}}

  function clearMarks() {{
    nodes.forEach(function (g) {{
      g.classList.remove('hl', 'hl-src', 'hl-dst', 'hl-match');
    }});
    edgeGroups.forEach(function (g) {{ g.classList.remove('hl-out', 'hl-in', 'hl-one'); }});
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
    selected = null;
    stage.classList.remove('focus');
    clearMarks();
    panel.innerHTML = '<span class="ph">点击图中节点或连线</span>';
  }}

  // 只有点击才会改变高亮（悬停不做任何事）
  nodes.forEach(function (g) {{
    const t = g.querySelector('title');
    if (!t) return;
    const id = t.textContent.trim();
    g.addEventListener('click', function (ev) {{
      ev.stopPropagation();
      if (selected && selected.kind === 'node' && selected.key === id) {{ reset(); return; }}
      selected = {{ kind: 'node', key: id }};
      showNode(id);
    }});
  }});

  GRAPH_EDGES.forEach(function (e) {{
    e.g.addEventListener('click', function (ev) {{
      ev.stopPropagation();
      if (selected && selected.kind === 'edge' && selected.key === e.g.id) {{ reset(); return; }}
      selected = {{ kind: 'edge', key: e.g.id }};
      showEdge(e);
    }});
  }});

  document.addEventListener('keydown', function (ev) {{
    if (ev.key === 'Escape') reset();
  }});
  stage.addEventListener('click', function () {{ reset(); }});
  document.getElementById('reset').addEventListener('click', reset);

  // 搜索：高亮名字包含关键词的节点（也不依赖鼠标位置）
  q.addEventListener('input', function () {{
    const k = q.value.trim().toLowerCase();
    if (!k) {{ reset(); return; }}
    selected = null;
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
  function zoomActual() {{
    const vb = svg.viewBox && svg.viewBox.baseVal;
    const w = vb && vb.width ? vb.width : svg.getBoundingClientRect().width;
    const sw = stage.clientWidth - 16;
    if (w && sw > 0) {{ zoom = w / sw; applyZoom(); }}
  }}
  document.getElementById('actual').addEventListener('click', function () {{ zoomActual(); stage.scrollTo(0, 0); }});
  stage.addEventListener('wheel', function (ev) {{
    if (!ev.ctrlKey) return;
    ev.preventDefault();
    zoom += ev.deltaY < 0 ? 0.1 : -0.1;
    applyZoom();
  }}, {{ passive: false }});
  // 默认按 1:1 显示（宽幅图在 100% 下文字太小），需要全貌时点“适应宽度”
  zoomActual();

  // 侧栏折叠
  const toggle = document.getElementById('toggle');
  function syncToggle() {{
    const closed = body.classList.contains('side-closed');
    toggle.textContent = closed ? '<' : '>';
    toggle.title = closed ? '展开侧栏' : '收起侧栏';
  }}
  toggle.addEventListener('click', function () {{
    body.classList.toggle('side-closed');
    syncToggle();
  }});
  syncToggle();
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
