import Foundation

// Reading a laid-out slide for PowerPoint, as Anthropic's html2pptx does: WebKit lays the slide out, then a script
// (run only in the export's offscreen web view, in Linda's own script world) walks the DOM and reports every box,
// text, image and table with where it is and how it looks. HTMLDeckPPTX writes them as native shapes, text boxes,
// pictures and tables; whatever PowerPoint can't draw natively (SVG, filters, clip paths, image or layered
// backgrounds, pseudo-elements, rotation) is reported as a raster, which the export pictures on its own.

/// What the measurement script reports for one slide. Positions are CSS pixels from the slide's top left.
nonisolated struct HTMLDeckMeasurement: Codable, Equatable, Sendable {
    var background: Background
    var items: [Item]

    struct Background: Codable, Equatable, Sendable {
        var color: String?
        var gradient: String?
        /// The background can't be drawn natively: it's pictured (raster id `background`).
        var raster: Bool
    }

    struct Rect: Codable, Equatable, Sendable {
        var x: Double
        var y: Double
        var w: Double
        var h: Double
    }

    struct Item: Codable, Equatable, Sendable {
        /// `shape`, `text`, `image`, `raster` or `table`.
        var type: String
        var rect: Rect
        var z: Double
        var shape: Shape?
        var text: Text?
        var image: Image?
        /// A raster's id (its element carries `data-linda-raster`) and whether it's the element `whole` or its `box`.
        var raster: String?
        var mode: String?
        var table: Table?
        var name: String?
    }

    struct Shape: Codable, Equatable, Sendable {
        var fill: String?
        var gradient: String?
        var line: Line?
        /// Borders that differ by side: top, right, bottom, left.
        var sides: [Line?]?
        var radius: Double
        var ellipse: Bool
        var shadow: Shadow?
        var opacity: Double
    }

    struct Line: Codable, Equatable, Sendable {
        var width: Double
        var color: String
        var dash: String?
    }

    struct Shadow: Codable, Equatable, Sendable {
        var x: Double
        var y: Double
        var blur: Double
        var color: String
    }

    struct Text: Codable, Equatable, Sendable {
        var paragraphs: [Paragraph]
        /// `t`, `ctr` or `b`.
        var anchor: String
        /// Lines the browser drew.
        var lines: Int
        /// How much wider the text is in the fonts PowerPoint gets than in the slide's (1 when the same or narrower).
        var widthRatio: Double?
    }

    struct Paragraph: Codable, Equatable, Sendable {
        var runs: [Run]
        /// `l`, `ctr`, `r` or `just`.
        var align: String
        var lineHeight: Double
        var spaceBefore: Double
        var bullet: Bullet?
        /// From the text box's left edge to the text (the bullet hangs in it).
        var indent: Double
    }

    struct Run: Codable, Equatable, Sendable {
        var text: String
        var font: String
        var size: Double
        var weight: Int
        var italic: Bool
        var color: String
        var underline: Bool
        var strike: Bool
        var spacing: Double
        var caps: Bool
        var opacity: Double
        /// A line break instead of text.
        var br: Bool?
    }

    struct Bullet: Codable, Equatable, Sendable {
        /// `char` or `number`.
        var kind: String
        var char: String?
        /// A CSS list-style-type for numbers (`decimal`, `lower-alpha`…).
        var style: String?
        var start: Int?
        var color: String?
    }

    struct Image: Codable, Equatable, Sendable {
        var src: String
        /// The part of the picture cut away on each side, as fractions: left, top, right, bottom.
        var crop: [Double]
        var radius: Double
        var ellipse: Bool
        var opacity: Double
    }

    struct Table: Codable, Equatable, Sendable {
        var columns: [Double]
        var rows: [Row]
    }

    struct Row: Codable, Equatable, Sendable {
        var height: Double
        var cells: [Cell]
    }

    struct Cell: Codable, Equatable, Sendable {
        var fill: String?
        var text: Text
        /// Top, right, bottom, left.
        var borders: [Line?]
        /// Top, right, bottom, left.
        var padding: [Double]
    }

    static func decode(_ json: String) -> HTMLDeckMeasurement? {
        try? JSONDecoder().decode(HTMLDeckMeasurement.self, from: Data(json.utf8))
    }
}

nonisolated enum HTMLDeckMeasureScript {
    /// Measures slide `index` and returns the measurement as JSON. Elements to be pictured get `data-linda-raster`.
    static let measure = #"""
    const slide = document.querySelector('.slide[data-slide="' + index + '"]');
    if (!slide) return JSON.stringify({ background: { raster: false }, items: [] });
    document.querySelectorAll('[data-linda-raster]').forEach(e => e.removeAttribute('data-linda-raster'));
    const S = slide.getBoundingClientRect();
    const items = [];
    let rasterCount = 0;
    const INLINE = new Set(['inline', 'inline-block', 'inline-flex', 'inline-grid']);
    const px = v => parseFloat(v) || 0;
    const R = r => ({ x: r.left - S.left, y: r.top - S.top, w: r.width, h: r.height });
    function alphaOf(c) {
      if (!c || c === 'transparent') return 0;
      const m = c.match(/rgba?\(([^)]+)\)/);
      if (!m) return 1;
      const p = m[1].split(/[\s,\/]+/).filter(Boolean);
      return p.length > 3 ? parseFloat(p[3]) : 1;
    }
    function opacityOf(el) {
      let o = 1;
      for (let e = el; e && e !== document.body; e = e.parentElement) o *= parseFloat(getComputedStyle(e).opacity);
      return o;
    }
    function zOf(el) {
      for (let e = el; e && e !== slide; e = e.parentElement) {
        const cs = getComputedStyle(e);
        if (cs.position !== 'static' && cs.zIndex !== 'auto') return parseInt(cs.zIndex) || 0;
      }
      return 0;
    }
    function rotated(t) {
      if (!t || t === 'none') return false;
      const m = t.match(/^matrix\(([^)]+)\)/);
      if (m) { const v = m[1].split(',').map(parseFloat); return Math.abs(v[1]) > 0.001 || Math.abs(v[2]) > 0.001; }
      return t.startsWith('matrix3d');
    }
    function hasPseudo(el) {
      for (const which of ['::before', '::after']) {
        const p = getComputedStyle(el, which);
        if (p.content && p.content !== 'none' && p.content !== 'normal' && p.display !== 'none') return true;
      }
      return false;
    }
    function wholeRaster(el, cs) {
      const tag = el.tagName.toLowerCase();
      if (tag === 'svg' || tag === 'canvas' || tag === 'video' || tag === 'math') return true;
      if (cs.filter !== 'none' || cs.clipPath !== 'none') return true;
      if ((cs.webkitMaskImage && cs.webkitMaskImage !== 'none') || (cs.maskImage && cs.maskImage !== 'none')) return true;
      if (cs.mixBlendMode !== 'normal' || rotated(cs.transform)) return true;
      if (cs.webkitBackgroundClip === 'text' || cs.backgroundClip === 'text') return true;
      if (px(cs.webkitTextStrokeWidth) > 0) return true;
      return false;
    }
    function radius(cs, r) {
      const corners = [cs.borderTopLeftRadius, cs.borderTopRightRadius, cs.borderBottomRightRadius, cs.borderBottomLeftRadius];
      let ellipse = true;
      const values = corners.map(v => {
        const first = (v || '0px').split(' ')[0];
        if (first.endsWith('%')) {
          const pct = parseFloat(first);
          if (pct < 50) ellipse = false;
          return pct / 100 * Math.min(r.w, r.h);
        }
        ellipse = false;
        return Math.min(px(first), Math.min(r.w, r.h) / 2);
      });
      const uniform = values.every(v => Math.abs(v - values[0]) < 0.75);
      return { r: values[0], ellipse: ellipse && values[0] > 0, uniform };
    }
    function splitTop(text) {
      const out = []; let depth = 0, cur = '';
      for (const ch of text) {
        if (ch === '(') depth++;
        if (ch === ')') depth--;
        if (ch === ',' && depth === 0) { out.push(cur.trim()); cur = ''; } else cur += ch;
      }
      if (cur.trim()) out.push(cur.trim());
      return out;
    }
    function shadowOf(text) {
      if (!text || text === 'none') return null;
      const layers = splitTop(text).filter(l => !l.includes('inset'));
      if (!layers.length) return null;
      const l = layers[0];
      const cm = l.match(/rgba?\([^)]*\)/);
      const nums = l.replace(/rgba?\([^)]*\)/, '').trim().split(/\s+/).map(px);
      if (!cm || alphaOf(cm[0]) === 0) return null;
      return { x: nums[0] || 0, y: nums[1] || 0, blur: nums[2] || 0, color: cm[0] };
    }
    function box(el, cs, r) {
      const fillA = alphaOf(cs.backgroundColor);
      const bgi = cs.backgroundImage;
      const widths = [cs.borderTopWidth, cs.borderRightWidth, cs.borderBottomWidth, cs.borderLeftWidth].map(px);
      const styles = [cs.borderTopStyle, cs.borderRightStyle, cs.borderBottomStyle, cs.borderLeftStyle];
      const colors = [cs.borderTopColor, cs.borderRightColor, cs.borderBottomColor, cs.borderLeftColor];
      const shown = widths.map((w, i) => w > 0 && styles[i] !== 'none' && styles[i] !== 'hidden' && alphaOf(colors[i]) > 0);
      const shadow = shadowOf(cs.boxShadow);
      const pseudo = hasPseudo(el);
      const hasBorder = shown.some(x => x);
      if (fillA === 0 && bgi === 'none' && !hasBorder && !shadow && !pseudo) return null;
      const rad = radius(cs, r);
      let raster = pseudo || !rad.uniform;
      const backdrop = cs.webkitBackdropFilter || cs.backdropFilter;
      if (backdrop && backdrop !== 'none') raster = true;
      let gradient = null;
      if (bgi !== 'none') {
        const layers = splitTop(bgi);
        if (layers.length === 1 && layers[0].startsWith('linear-gradient(') && fillA === 0) gradient = layers[0]; else raster = true;
        // A see-through gradient (a scrim) goes as a picture: some readers, Quick Look among them, draw its stops opaque.
        if (gradient && (/transparent/.test(gradient)
            || Array.from(gradient.matchAll(/rgba\([^)]*,\s*([\d.]+)\)/g)).some(m => parseFloat(m[1]) < 1))) {
          gradient = null; raster = true;
        }
      }
      let line = null, sides = null;
      if (hasBorder) {
        const uniform = shown.every(x => x) && widths.every(w => Math.abs(w - widths[0]) < 0.5)
          && colors.every(c => c === colors[0]) && styles.every(s => s === styles[0]);
        if (uniform) line = { width: widths[0], color: colors[0], dash: styles[0] };
        else if (rad.r > 0.5) raster = true;
        else sides = widths.map((w, i) => shown[i] ? { width: w, color: colors[i], dash: styles[i] } : null);
      }
      return { raster, shape: { fill: fillA > 0 ? cs.backgroundColor : null, gradient, line, sides, radius: rad.r,
                                ellipse: rad.ellipse, shadow, opacity: opacityOf(el) } };
    }
    function clipRect(el, r) {
      let x0 = Math.max(r.x, 0), y0 = Math.max(r.y, 0), x1 = Math.min(r.x + r.w, S.width), y1 = Math.min(r.y + r.h, S.height);
      for (let e = el.parentElement; e && e !== slide; e = e.parentElement) {
        const cs = getComputedStyle(e);
        if (cs.overflowX !== 'visible' || cs.overflowY !== 'visible') {
          const a = R(e.getBoundingClientRect());
          x0 = Math.max(x0, a.x); y0 = Math.max(y0, a.y); x1 = Math.min(x1, a.x + a.w); y1 = Math.min(y1, a.y + a.h);
        }
      }
      return { x: x0, y: y0, w: Math.max(0, x1 - x0), h: Math.max(0, y1 - y0) };
    }
    function pushRaster(el, mode, r, z) {
      const id = 'r' + (rasterCount++);
      el.setAttribute('data-linda-raster', id);
      items.push({ type: 'raster', rect: r, z, raster: id, mode, name: el.tagName.toLowerCase() });
    }
    function contentRect(el, cs) {
      const r = R(el.getBoundingClientRect());
      const l = px(cs.borderLeftWidth) + px(cs.paddingLeft), t = px(cs.borderTopWidth) + px(cs.paddingTop);
      const rr = px(cs.borderRightWidth) + px(cs.paddingRight), b = px(cs.borderBottomWidth) + px(cs.paddingBottom);
      return { x: r.x + l, y: r.y + t, w: Math.max(1, r.w - l - rr), h: Math.max(1, r.h - t - b) };
    }
    function lineHeight(cs) { return cs.lineHeight === 'normal' ? px(cs.fontSize) * 1.2 : px(cs.lineHeight); }
    function align(cs) {
      const a = cs.textAlign;
      if (a === 'center' || a === '-webkit-center') return 'ctr';
      if (a === 'right' || a === 'end' || a === '-webkit-right') return 'r';
      if (a === 'justify') return 'just';
      return 'l';
    }
    function capitalize(t) { return t.replace(/(^|\s)(\p{L})/gu, (m, s, c) => s + c.toUpperCase()); }
    function run(el, text) {
      const s = getComputedStyle(el);
      const tt = s.textTransform;
      let t = text;
      if (tt === 'lowercase') t = t.toLowerCase(); else if (tt === 'capitalize') t = capitalize(t);
      const deco = s.textDecorationLine || s.webkitTextDecorationsInEffect || '';
      return { text: t, font: s.fontFamily, size: px(s.fontSize), weight: parseInt(s.fontWeight) || 400,
               italic: s.fontStyle !== 'normal', color: s.color, underline: deco.includes('underline'),
               strike: deco.includes('line-through'), spacing: s.letterSpacing === 'normal' ? 0 : px(s.letterSpacing),
               caps: tt === 'uppercase', opacity: opacityOf(el) };
    }
    function runsOf(block, cs) {
      const pre = cs.whiteSpace.startsWith('pre') || cs.whiteSpace === 'break-spaces';
      const runs = [];
      (function collect(node) {
        for (const child of node.childNodes) {
          if (child.nodeType === 3) {
            const el = child.parentElement;
            if (pre) {
              child.nodeValue.split('\n').forEach((part, i) => {
                if (i > 0) runs.push({ br: true });
                if (part) runs.push(run(el, part));
              });
            } else runs.push(run(el, child.nodeValue));
          } else if (child.nodeType === 1) {
            if (child.tagName === 'BR') { runs.push({ br: true }); continue; }
            const ccs = getComputedStyle(child);
            if (ccs.display === 'none' || ccs.visibility === 'hidden') continue;
            collect(child);
          }
        }
      })(block);
      if (!pre) {
        let lastSpace = true;
        for (const r of runs) {
          if (r.br) { lastSpace = true; continue; }
          r.text = r.text.replace(/[ \t\n\r\f]+/g, ' ');
          if (lastSpace && r.text.startsWith(' ')) r.text = r.text.slice(1);
          if (r.text.length) lastSpace = r.text.endsWith(' ');
        }
        for (let i = runs.length - 1; i >= 0; i--) {
          const r = runs[i];
          if (r.br) break;
          r.text = r.text.replace(/ +$/, '');
          if (r.text.length) break;
        }
      }
      // Trailing line breaks draw nothing.
      while (runs.length && runs[runs.length - 1].br) runs.pop();
      const out = runs.filter(r => r.br || r.text.length);
      return out.map(r => r.br ? { text: '', font: '', size: 0, weight: 400, italic: false, color: '', underline: false,
                                   strike: false, spacing: 0, caps: false, opacity: 1, br: true } : r);
    }
    const measureCanvas = document.createElement('canvas').getContext('2d');
    function pptFamily(family) {
      const first = (family.split(',')[0] || '').trim().replace(/^["']|["']$/g, '');
      const key = first.toLowerCase();
      if (['-apple-system', 'system-ui', 'blinkmacsystemfont', 'sf pro', 'sf pro text', 'sf pro display', 'sans-serif',
           'ui-sans-serif', 'ui-rounded', 'sf pro rounded', 'helvetica', 'arial', ''].includes(key)) return '"Helvetica Neue"';
      if (['new york', 'ui-serif', 'serif', 'times', 'times new roman'].includes(key)) return 'Georgia';
      if (['ui-monospace', 'sf mono', 'monospace', 'courier', 'courier new', 'monaco'].includes(key)) return 'Menlo';
      return '"' + first + '"';
    }
    function widthRatio(runs) {
      let original = 0, mapped = 0;
      for (const r of runs) {
        if (r.br || !r.text) continue;
        const style = (r.italic ? 'italic ' : '') + r.weight + ' ' + r.size + 'px ';
        const text = r.caps ? r.text.toUpperCase() : r.text;
        const extra = r.spacing * text.length;
        measureCanvas.font = style + r.font;
        original += measureCanvas.measureText(text).width + extra;
        measureCanvas.font = style + pptFamily(r.font);
        mapped += measureCanvas.measureText(text).width + extra;
      }
      return original > 0 ? Math.max(1, mapped / original) : 1;
    }
    function lineCount(el, lh) {
      const range = document.createRange();
      range.selectNodeContents(el);
      const rects = Array.from(range.getClientRects()).filter(q => q.width > 0.5 && q.height > 0.5);
      if (!rects.length) return 1;
      const top = Math.min(...rects.map(q => q.top)), bottom = Math.max(...rects.map(q => q.bottom));
      return Math.max(1, Math.round((bottom - top) / Math.max(lh, 1)));
    }
    function anchorOf(cs) {
      const flex = cs.display.includes('flex');
      const grid = cs.display.includes('grid');
      if ((flex && cs.flexDirection.startsWith('row') && cs.alignItems === 'center')
          || (flex && cs.flexDirection.startsWith('column') && cs.justifyContent === 'center')
          || (grid && (cs.alignItems === 'center' || cs.alignContent === 'center'))
          || cs.display === 'table-cell' && cs.verticalAlign === 'middle') return 'ctr';
      if ((flex && cs.flexDirection.startsWith('row') && cs.alignItems === 'flex-end')
          || (flex && cs.flexDirection.startsWith('column') && cs.justifyContent === 'flex-end')
          || cs.display === 'table-cell' && cs.verticalAlign === 'bottom') return 'b';
      return 't';
    }
    function hAlign(cs) {
      const flex = cs.display.includes('flex');
      if (flex && cs.flexDirection.startsWith('row') && cs.justifyContent === 'center') return 'ctr';
      if (flex && cs.flexDirection.startsWith('column') && cs.alignItems === 'center') return 'ctr';
      return align(cs);
    }
    function textData(el, cs) {
      const runs = runsOf(el, cs);
      if (!runs.some(r => !r.br)) return null;
      const lh = lineHeight(cs);
      return { paragraphs: [{ runs, align: hAlign(cs), lineHeight: lh, spaceBefore: 0, bullet: null, indent: 0 }],
               anchor: anchorOf(cs), lines: lineCount(el, lh), widthRatio: widthRatio(runs) };
    }
    function blocky(e) {
      const d = getComputedStyle(e).display;
      return !(INLINE.has(d) || d === 'none' || e.tagName === 'BR');
    }
    function isTextBlock(el) {
      if (!el.textContent.trim()) return false;
      for (const e of el.querySelectorAll('*')) {
        if (blocky(e)) return false;
        const t = e.tagName.toLowerCase();
        if (t === 'img' || t === 'svg' || t === 'canvas' || t === 'video') return false;
        if (wholeRaster(e, getComputedStyle(e))) return false;
      }
      return true;
    }
    function inlineDecorations(block, z) {
      for (const e of block.querySelectorAll('*')) {
        const cs = getComputedStyle(e);
        if (cs.display === 'none' || cs.visibility === 'hidden') continue;
        const r = R(e.getBoundingClientRect());
        const b = box(e, cs, r);
        if (!b) continue;
        if (b.raster) { pushRaster(e, 'box', r, z); continue; }
        const rects = cs.display === 'inline' ? Array.from(e.getClientRects()).map(R) : [r];
        for (const q of rects) items.push({ type: 'shape', rect: q, z, shape: b.shape, name: e.tagName.toLowerCase() });
      }
    }
    function bulletOf(li) {
      const cs = getComputedStyle(li);
      const type = cs.listStyleType;
      if (cs.display !== 'list-item' || type === 'none') return null;
      const marker = getComputedStyle(li, '::marker');
      const chars = { disc: '•', circle: '◦', square: '▪' };
      if (chars[type]) return { kind: 'char', char: chars[type], color: marker.color || cs.color };
      if (type.startsWith('"') || type.startsWith("'")) return { kind: 'char', char: type.slice(1, -1).trim() || '•', color: marker.color };
      const siblings = Array.from(li.parentElement.children).filter(c => c.tagName === 'LI');
      const start = (li.parentElement.start || 1);
      return { kind: 'number', style: type, start: li.value || start + siblings.indexOf(li), color: marker.color || cs.color };
    }
    function listItem(list, cs, z) {
      const lis = Array.from(list.children);
      const r = R(list.getBoundingClientRect());
      const left = r.x + px(cs.borderLeftWidth);
      const top = r.y + px(cs.borderTopWidth) + px(cs.paddingTop);
      const right = r.x + r.w - px(cs.borderRightWidth) - px(cs.paddingRight);
      let previousBottom = null, lines = 0;
      const paragraphs = [];
      for (const li of lis) {
        const lcs = getComputedStyle(li);
        const content = contentRect(li, lcs);
        const runs = runsOf(li, lcs);
        if (!runs.length) continue;
        const lh = lineHeight(lcs);
        lines += lineCount(li, lh);
        const liRect = R(li.getBoundingClientRect());
        paragraphs.push({ runs, align: align(lcs), lineHeight: lh,
                          spaceBefore: previousBottom === null ? 0 : Math.max(0, liRect.y - previousBottom),
                          bullet: bulletOf(li), indent: content.x - left });
        previousBottom = liRect.y + liRect.h;
      }
      if (!paragraphs.length) return null;
      const firstTop = R(lis[0].getBoundingClientRect()).y;
      return { type: 'text', rect: { x: left, y: Math.max(top, firstTop), w: right - left, h: (previousBottom || top) - firstTop },
               z, text: { paragraphs, anchor: 't', lines, widthRatio: widthRatio(paragraphs.flatMap(p => p.runs)) },
               name: list.tagName.toLowerCase() };
    }
    function simpleList(list) {
      const children = Array.from(list.children);
      if (!children.length || children.some(c => c.tagName !== 'LI')) return false;
      return children.every(li => {
        const cs = getComputedStyle(li);
        if (cs.display === 'none') return true;
        const b = box(li, cs, R(li.getBoundingClientRect()));
        return !b && isTextBlock(li);
      });
    }
    function simpleTable(t) {
      if (!t.rows || !t.rows.length) return false;
      for (const c of t.querySelectorAll('td, th')) {
        if ((c.rowSpan || 1) > 1 || (c.colSpan || 1) > 1) return false;
        if (c.textContent.trim() && !isTextBlock(c)) return false;
        if (!c.textContent.trim() && c.querySelector('*')) return false;
      }
      const counts = Array.from(t.rows).map(r => r.cells.length);
      return counts.every(n => n === counts[0]);
    }
    function lineOf(w, s, c) {
      return w > 0 && s !== 'none' && s !== 'hidden' && alphaOf(c) > 0 ? { width: w, color: c, dash: s } : null;
    }
    function tableItem(t, z) {
      const rows = Array.from(t.rows);
      const columns = Array.from(rows[0].cells).map(c => c.getBoundingClientRect().width);
      const out = rows.map(row => {
        const rcs = getComputedStyle(row);
        const group = row.parentElement ? getComputedStyle(row.parentElement) : null;
        return { height: row.getBoundingClientRect().height, cells: Array.from(row.cells).map(cell => {
          const cs = getComputedStyle(cell);
          let fill = alphaOf(cs.backgroundColor) > 0 ? cs.backgroundColor
            : alphaOf(rcs.backgroundColor) > 0 ? rcs.backgroundColor
            : group && alphaOf(group.backgroundColor) > 0 ? group.backgroundColor : null;
          const text = textData(cell, cs) || { paragraphs: [{ runs: [], align: align(cs), lineHeight: lineHeight(cs),
                                                                spaceBefore: 0, bullet: null, indent: 0 }], anchor: 't', lines: 1 };
          text.anchor = cs.verticalAlign === 'middle' ? 'ctr' : cs.verticalAlign === 'bottom' ? 'b' : 't';
          return { fill, text,
                   borders: [lineOf(px(cs.borderTopWidth), cs.borderTopStyle, cs.borderTopColor),
                             lineOf(px(cs.borderRightWidth), cs.borderRightStyle, cs.borderRightColor),
                             lineOf(px(cs.borderBottomWidth), cs.borderBottomStyle, cs.borderBottomColor),
                             lineOf(px(cs.borderLeftWidth), cs.borderLeftStyle, cs.borderLeftColor)],
                   padding: [px(cs.paddingTop), px(cs.paddingRight), px(cs.paddingBottom), px(cs.paddingLeft)] };
        }) };
      });
      return { type: 'table', rect: R(t.getBoundingClientRect()), z, table: { columns, rows: out }, name: 'table' };
    }
    function pushImage(el, cs, r, z) {
      if (!el.complete || !el.naturalWidth) return;
      const nw = el.naturalWidth, nh = el.naturalHeight;
      const fit = cs.objectFit;
      let draw = { ...r }, crop = [0, 0, 0, 0];
      if (fit === 'cover') {
        const scale = Math.max(r.w / nw, r.h / nh);
        const vw = r.w / scale, vh = r.h / scale;
        const pos = cs.objectPosition.split(' ').map(v => v.endsWith('%') ? parseFloat(v) / 100 : 0.5);
        const cx = (nw - vw) * (pos[0] ?? 0.5), cy = (nh - vh) * (pos[1] ?? 0.5);
        crop = [cx / nw, cy / nh, (nw - vw - cx) / nw, (nh - vh - cy) / nh];
      } else if (fit === 'contain' || fit === 'scale-down') {
        const scale = Math.min(r.w / nw, r.h / nh, fit === 'scale-down' ? 1 : Infinity);
        const w = nw * scale, h = nh * scale;
        draw = { x: r.x + (r.w - w) / 2, y: r.y + (r.h - h) / 2, w, h };
      }
      // Cut to what the boxes around it show.
      const clip = clipRect(el, draw);
      if (clip.w < 1 || clip.h < 1) return;
      const fx = draw.w / (1 - crop[0] - crop[2]), fy = draw.h / (1 - crop[1] - crop[3]);
      crop = [crop[0] + (clip.x - draw.x) / fx, crop[1] + (clip.y - draw.y) / fy,
              crop[2] + (draw.x + draw.w - clip.x - clip.w) / fx, crop[3] + (draw.y + draw.h - clip.y - clip.h) / fy];
      let rad = radius(cs, clip);
      if (rad.r === 0) {
        // A rounded box that cuts it off rounds it.
        for (let e = el.parentElement; e && e !== slide; e = e.parentElement) {
          const ecs = getComputedStyle(e);
          if (ecs.overflowX === 'visible' && ecs.overflowY === 'visible') continue;
          const a = R(e.getBoundingClientRect());
          const er = radius(ecs, a);
          if (er.r > 0 && Math.abs(a.x - clip.x) < 2 && Math.abs(a.y - clip.y) < 2 && Math.abs(a.w - clip.w) < 2 && Math.abs(a.h - clip.h) < 2) rad = er;
          break;
        }
      }
      items.push({ type: 'image', rect: clip, z, image: { src: el.currentSrc || el.src, crop, radius: rad.r, ellipse: rad.ellipse,
                                                         opacity: opacityOf(el) }, name: el.alt || 'image' });
    }
    function looseText(node, el, cs, z) {
      const range = document.createRange();
      range.selectNodeContents(node);
      const q = range.getBoundingClientRect();
      if (q.width < 0.5) return;
      const r = run(el, node.nodeValue.replace(/[ \t\n\r\f]+/g, ' ').trim());
      if (!r.text) return;
      const lh = lineHeight(cs);
      items.push({ type: 'text', rect: R(q), z, text: { paragraphs: [{ runs: [r], align: 'l', lineHeight: lh, spaceBefore: 0,
                                                                       bullet: null, indent: 0 }], anchor: 't',
                                                    lines: Math.max(1, Math.round(q.height / lh)), widthRatio: widthRatio([r]) },
                   name: 'text' });
    }
    function walk(el) {
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || parseFloat(cs.opacity) === 0) return;
      if (el.tagName === 'ASIDE' && el.classList.contains('notes')) return;
      const hidden = cs.visibility === 'hidden';
      const r = R(el.getBoundingClientRect());
      const z = zOf(el);
      if (!hidden && wholeRaster(el, cs)) { if (r.w > 0 && r.h > 0) pushRaster(el, 'whole', r, z); return; }
      if (!hidden && cs.display !== 'contents') {
        const b = box(el, cs, r);
        if (b) {
          if (b.raster) pushRaster(el, 'box', r, z);
          else items.push({ type: 'shape', rect: clipRect(el, r), z, shape: b.shape, name: el.tagName.toLowerCase() });
        }
      }
      const tag = el.tagName;
      if (tag === 'IMG') { if (!hidden) pushImage(el, cs, r, z); return; }
      if (tag === 'TABLE' && simpleTable(el)) { items.push(tableItem(el, z)); return; }
      if ((tag === 'UL' || tag === 'OL') && !hidden && simpleList(el)) { const l = listItem(el, cs, z); if (l) items.push(l); return; }
      if (!hidden && isTextBlock(el)) {
        inlineDecorations(el, z);
        const t = textData(el, cs);
        if (t) items.push({ type: 'text', rect: contentRect(el, cs), z, text: t, name: tag.toLowerCase() });
        return;
      }
      for (const node of el.childNodes) {
        if (node.nodeType === 3 && node.nodeValue.trim() && !hidden) looseText(node, el, cs, z);
        else if (node.nodeType === 1) walk(node);
      }
    }
    const scs = getComputedStyle(slide);
    const background = { color: alphaOf(scs.backgroundColor) > 0 ? scs.backgroundColor : null, gradient: null, raster: false };
    if (scs.backgroundImage !== 'none') {
      const layers = splitTop(scs.backgroundImage);
      if (layers.length === 1 && layers[0].startsWith('linear-gradient(')) background.gradient = layers[0];
      else background.raster = true;
    }
    if (hasPseudo(slide)) background.raster = true;
    if (background.raster) slide.setAttribute('data-linda-raster', 'background');
    for (const node of slide.childNodes) {
      if (node.nodeType === 1) walk(node);
      else if (node.nodeType === 3 && node.nodeValue.trim()) looseText(node, slide, scs, 0);
    }
    return JSON.stringify({ background, items });
    """#

    /// Shows only the element marked `data-linda-raster="<id>"` (all of it for `whole`; its own box, without its text
    /// or what's in it, for `box`), on a clear page, so it can be pictured alone.
    static func isolate(_ id: String, mode: String) -> String {
        let target = "[data-linda-raster=\"\(id)\"]"
        let own = mode == "whole"
            ? "\(target), \(target) * { visibility: visible !important; }"
            : "\(target) { visibility: visible !important; -webkit-text-fill-color: transparent !important; text-shadow: none !important; } "
                + "\(target)::before, \(target)::after { -webkit-text-fill-color: currentcolor !important; } "
                + "\(target) * { visibility: hidden !important; }"
        return "html, body { background: transparent !important; } .slide, .slide * { visibility: hidden !important; } " + own
    }
}
