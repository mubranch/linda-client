import Foundation

// Example HTML decks: the model's reference for what a strong deck looks like in Linda's format (theme variables
// and utility classes, little CSS of its own), and the decks the tests render and export.

nonisolated enum HTMLDeckExamples {
    /// How the model writes an HTML deck, for the tool's instructions.
    static let guide = """
    An HTML deck is front matter (optional `title:` and `theme:`), then one `<style>` block for the deck's own CSS, then \
    one `<section class="slide">` per slide. Each slide is a 1280×720 px frame: lay it out with flex or grid, never \
    with scrolling. Put speaker notes in `<aside class="notes">` inside the slide. Use the theme's variables (`var(--bg)`, \
    `--text`, `--muted`, `--accent`, `--accent2`, `--surface`, `--hairline`, `--on-accent`, `--accent-soft`, \
    `--font-heading`, `--font-body`, `--font-mono`, `--radius-sm`, `--radius`, `--radius-lg`, `--pad`, `--gap`, \
    `--text-xs` … `--text-4xl`) so the deck follows its theme, and the utility classes (`pad stack row grid-2 grid-3 \
    grid-4 split center middle between grow full gap-sm gap-lg mt-auto display headline title subtitle lead eyebrow \
    muted accent card card-outline card-accent pill stat stat-value stat-label icon bar-accent divider dot quote cite \
    cover scrim invert accent-bg`). No scripts, no external fonts or CSS; images are `<img src="https://…">` or the \
    server's file URLs. Inline SVG is fine for icons and diagrams. Keep text real text (not images) so it stays editable. \
    Restyle the theme's look as you like (colors, borders, corners, type), but keep every slide's content inside its \
    1280×720 frame: `--pad` is only the slide's outer margin, so never use it for padding inside a slide (pad cards and \
    panels 24–40px); if you restyle a theme class such as `.card`, change its look, not its padding or size; for \
    columns use `grid-2` … `grid-5`, or `repeat(n, minmax(0, 1fr))` in your own grids, never plain `1fr`, which lets \
    wide content push columns past the slide; with three or more cards in a row keep their headings at `--text-lg` or \
    smaller and their text to a short sentence; and don't place text over other content with absolute positioning \
    unless the slide has room for both.
    """

    /// A short deck for the model's instructions: a title slide, a slide of numbers and a two-column slide.
    static let sample = #"""
    <document id="northwind-update" kind="slides" title="Northwind update">
    ---
    title: Northwind update
    theme: midnight
    ---
    <style>
      .stat-card { padding: 36px; border-radius: var(--radius-lg); background: var(--surface); }
    </style>
    <section class="slide pad stack between">
      <div class="pill">Q3 · 2026</div>
      <h1 class="display w-lg">Energy that plans itself.</h1>
      <p class="lead w-md">What we shipped, what it earned, and what comes next.</p>
      <aside class="notes">Open with the one-line promise.</aside>
    </section>
    <section class="slide pad stack gap-lg">
      <div class="eyebrow">Traction</div>
      <h2>Twelve months in the field</h2>
      <div class="grid-3 grow">
        <div class="stat-card stack between"><div class="stat-value">$4.2M</div><div class="stat-label">ARR, up from $0.6M</div></div>
        <div class="stat-card stack between"><div class="stat-value accent2">31%</div><div class="stat-label">Lower peak-hour bills</div></div>
        <div class="stat-card stack between"><div class="stat-value">1,840</div><div class="stat-label">Buildings online</div></div>
      </div>
    </section>
    <section class="slide pad grid-2 gap-xl items-center">
      <h2 class="title">Next quarter</h2>
      <ol class="stack gap-sm big"><li>Heat pumps in three new states</li><li>Utility marketplace</li><li>Fleet charging partners</li></ol>
    </section>
    </document>
    """#

    static let pitch = #"""
    ---
    title: Northwind — Series A
    theme: midnight
    ---
    <style>
      .glow { position: absolute; width: 760px; height: 760px; right: -220px; top: -260px; border-radius: 50%;
        background: radial-gradient(circle, color-mix(in srgb, var(--accent) 55%, transparent) 0%, transparent 68%); }
      .glow2 { position: absolute; width: 520px; height: 520px; left: -160px; bottom: -280px; border-radius: 50%;
        background: radial-gradient(circle, color-mix(in srgb, var(--accent2) 35%, transparent) 0%, transparent 70%); }
      .hero { position: relative; z-index: 1; }
      .foot { position: absolute; left: var(--pad); right: var(--pad); bottom: 48px; display: flex; justify-content: space-between;
        font-size: var(--text-xs); color: var(--muted); }
      .stat-card { padding: 36px 34px; border-radius: var(--radius-lg); background: var(--surface); border: 1px solid var(--hairline); }
      .stat-card .stat-value { font-size: 76px; }
      .versus .card { padding: 40px; }
      .versus li { list-style: none; position: relative; padding-left: 40px; }
      .check { position: absolute; left: 0; top: 4px; width: 26px; height: 26px; border-radius: 50%; display: flex;
        align-items: center; justify-content: center; font-size: 15px; font-weight: 700; }
      .no { background: color-mix(in srgb, var(--muted) 25%, transparent); color: var(--muted); }
      .yes { background: var(--accent); color: var(--on-accent); }
      .track { position: relative; }
      .track .line { position: absolute; left: 8px; right: 8px; top: 7px; height: 2px; background: var(--hairline); }
      .track .line-done { position: absolute; left: 8px; width: 52%; top: 7px; height: 2px; background: var(--accent); }
      .milestone .dot { position: relative; z-index: 1; }
      .milestone.next .dot { background: var(--bg); border: 2px solid var(--accent); }
      .quote-mark { font-family: var(--font-heading); font-size: 160px; line-height: 0.6; color: var(--accent); height: 70px; }
    </style>

    <section class="slide pad">
      <div class="glow"></div>
      <div class="glow2"></div>
      <div class="hero stack gap-lg" style="margin-top: 96px;">
        <div class="pill">Series A · 2026</div>
        <h1 class="display w-lg">Energy that plans itself.</h1>
        <p class="lead w-md">Northwind turns every building's batteries, heat pumps and chargers into one grid asset that earns while it saves.</p>
      </div>
      <div class="foot"><span>northwind.energy</span><span>Confidential</span></div>
      <aside class="notes">Open with the one-line promise. Pause after "earns while it saves".</aside>
    </section>

    <section class="slide pad stack gap-lg">
      <div class="stack gap-sm">
        <div class="eyebrow">Traction</div>
        <h2>Twelve months in the field</h2>
      </div>
      <div class="grid-3 grow items-stretch">
        <div class="stat-card stack between">
          <div class="stat-value">$4.2M</div>
          <div class="stat-label">Annual recurring revenue, up from $0.6M a year ago</div>
        </div>
        <div class="stat-card stack between">
          <div class="stat-value accent2">31%</div>
          <div class="stat-label">Average cut in customers' peak-hour energy bills</div>
        </div>
        <div class="stat-card stack between">
          <div class="stat-value">1,840</div>
          <div class="stat-label">Buildings online across 6 utility territories</div>
        </div>
      </div>
      <aside class="notes">Revenue is net of hardware pass-through.</aside>
    </section>

    <section class="slide pad stack gap-lg versus">
      <div class="stack gap-sm">
        <div class="eyebrow">Why now</div>
        <h2>From reactive to planned</h2>
      </div>
      <div class="grid-2 grow">
        <div class="card stack">
          <h4 class="muted">Today</h4>
          <ul class="stack gap-sm">
            <li><span class="check no">✕</span>Devices run on fixed schedules</li>
            <li><span class="check no">✕</span>Demand charges set by one bad hour</li>
            <li><span class="check no">✕</span>Grid programs need manual enrollment</li>
          </ul>
        </div>
        <div class="card stack" style="background: var(--accent-soft); border: 1.5px solid var(--accent);">
          <h4 class="accent">With Northwind</h4>
          <ul class="stack gap-sm">
            <li><span class="check yes">✓</span>A plan for every device, every 5 minutes</li>
            <li><span class="check yes">✓</span>Peaks shaved before they happen</li>
            <li><span class="check yes">✓</span>Grid revenue earned automatically</li>
          </ul>
        </div>
      </div>
    </section>

    <section class="slide pad stack gap-xl">
      <div class="stack gap-sm">
        <div class="eyebrow">Roadmap</div>
        <h2>What the round unlocks</h2>
      </div>
      <div class="track">
        <div class="line"></div>
        <div class="line-done"></div>
        <div class="grid-4">
          <div class="milestone stack gap-sm"><div class="dot"></div><div class="bold big">Q1</div><div class="muted small">Heat pump control in 3 new states</div></div>
          <div class="milestone stack gap-sm"><div class="dot"></div><div class="bold big">Q2</div><div class="muted small">Utility marketplace launch</div></div>
          <div class="milestone next stack gap-sm"><div class="dot"></div><div class="bold big">Q3</div><div class="muted small">Fleet EV charging partners</div></div>
          <div class="milestone next stack gap-sm"><div class="dot"></div><div class="bold big">Q4</div><div class="muted small">10,000 buildings online</div></div>
        </div>
      </div>
      <div class="row mt-auto">
        <div class="pill">Raising $18M</div>
        <div class="pill-outline">24 months of runway</div>
      </div>
    </section>

    <section class="slide pad center invert">
      <div class="stack items-center gap-lg w-lg">
        <div class="quote-mark">“</div>
        <p class="quote">We stopped thinking about energy. Northwind just runs it, and our bills went down a third.</p>
        <div class="row gap-sm">
          <div class="bar-accent"></div>
          <div class="cite">Dana Ruiz, Facilities Director, Harbor Schools</div>
        </div>
      </div>
    </section>
    """#

    static let technical = #"""
    ---
    title: Inside the sync engine
    theme: slate
    ---
    <style>
      .node { padding: 22px 26px; border-radius: var(--radius); background: var(--surface); border: 1.5px solid var(--hairline);
        text-align: center; }
      .node .name { font-weight: 700; font-size: var(--text-base); }
      .node .what { color: var(--muted); font-size: var(--text-xs); margin-top: 4px; }
      .node.key { border-color: var(--accent); background: var(--accent-soft); }
      .arrow { color: var(--accent); font-size: 34px; font-weight: 300; text-align: center; }
      .lane { display: grid; grid-template-columns: minmax(0, 1fr) 64px minmax(0, 1fr) 64px minmax(0, 1fr); align-items: center; }
      .label { font-size: var(--text-xs); color: var(--muted); letter-spacing: 0.08em; text-transform: uppercase; }
      .kw { color: var(--accent); }
      .str { color: var(--accent2); }
      .cm { color: var(--muted); }
      .metric td:last-child, .metric th:last-child { text-align: right; }
    </style>

    <section class="slide pad stack between">
      <div class="row gap-sm"><span class="dot"></span><span class="label">Engineering review · Sync v3</span></div>
      <div class="stack gap-lg">
        <h1 class="headline w-lg">Inside the sync engine</h1>
        <p class="lead w-md">How three devices agree on one document in under 80 ms, and what we change next quarter.</p>
      </div>
      <div class="row small muted"><span>Platform team</span><span>·</span><span>December 2026</span></div>
    </section>

    <section class="slide pad stack gap-lg">
      <div class="stack gap-sm">
        <div class="eyebrow">Architecture</div>
        <h2>One write, three hops</h2>
      </div>
      <div class="stack gap-lg grow middle">
        <div class="lane">
          <div class="node"><div class="name">Client</div><div class="what">Local CRDT, offline queue</div></div>
          <div class="arrow">→</div>
          <div class="node key"><div class="name">Relay</div><div class="what">Fan-out, presence, auth</div></div>
          <div class="arrow">→</div>
          <div class="node"><div class="name">Store</div><div class="what">Append-only log, snapshots</div></div>
        </div>
        <div class="lane">
          <div class="node"><div class="name">Peer A</div><div class="what">Applies remote ops</div></div>
          <div class="arrow">←</div>
          <div class="node"><div class="name">Merge</div><div class="what">Deterministic, idempotent</div></div>
          <div class="arrow">←</div>
          <div class="node"><div class="name">Compactor</div><div class="what">Every 500 ops</div></div>
        </div>
      </div>
      <aside class="notes">The relay never interprets ops; it only orders and forwards them.</aside>
    </section>

    <section class="slide pad split gap-xl">
      <div class="stack gap-lg middle" style="padding-right: 24px;">
        <div class="eyebrow">The merge rule</div>
        <h2 class="title">Last writer wins, per field</h2>
        <p class="lead">Each field carries a Lamport clock. Ties break on the replica id, so every device lands on the same answer without talking to the others.</p>
      </div>
      <div class="stack middle">
        <pre><code><span class="kw">func</span> merge(_ a: Field, _ b: Field) -&gt; Field {
      <span class="kw">if</span> a.clock != b.clock {
        <span class="kw">return</span> a.clock &gt; b.clock ? a : b
      }
      <span class="cm">// Same clock: the higher replica wins.</span>
      <span class="kw">return</span> a.replica &gt; b.replica ? a : b
    }</code></pre>
      </div>
    </section>

    <section class="slide pad stack gap-lg">
      <div class="stack gap-sm">
        <div class="eyebrow">Latency</div>
        <h2>Where the 80 ms goes</h2>
      </div>
      <table class="metric">
        <thead><tr><th>Stage</th><th>p50</th><th>p95</th></tr></thead>
        <tbody>
          <tr><td>Encode and queue</td><td>3 ms</td><td>6 ms</td></tr>
          <tr><td>Client → relay</td><td>21 ms</td><td>48 ms</td></tr>
          <tr><td>Relay fan-out</td><td>4 ms</td><td>9 ms</td></tr>
          <tr><td>Relay → peer</td><td>22 ms</td><td>51 ms</td></tr>
          <tr><td><strong>Total</strong></td><td><strong>50 ms</strong></td><td><strong>114 ms</strong></td></tr>
        </tbody>
      </table>
    </section>

    <section class="slide pad grid-2 gap-xl items-center">
      <div class="stack gap-lg">
        <div class="eyebrow">Next quarter</div>
        <h2 class="title">Three changes</h2>
      </div>
      <ol class="stack gap-sm big">
        <li>Batch acknowledgements to halve relay writes</li>
        <li>Move snapshots to the edge for cold starts</li>
        <li>Ship the <code>sync-inspector</code> for support</li>
      </ol>
    </section>
    """#

    static let editorial = #"""
    ---
    title: The Quiet Coast
    theme: paper
    ---
    <style>
      .bleed { position: absolute; inset: 0; }
      .bleed img { width: 100%; height: 100%; object-fit: cover; }
      .over { position: absolute; left: var(--pad); right: var(--pad); bottom: 72px; color: #fff; }
      .over .eyebrow { color: #fff; opacity: 0.85; }
      .giant { font-family: var(--font-heading); font-size: 132px; line-height: 0.92; letter-spacing: -0.035em; font-weight: 600; }
      .statement { font-family: var(--font-heading); font-size: 76px; line-height: 1.06; letter-spacing: -0.02em; font-weight: 500; }
      .statement em { color: var(--accent); font-style: italic; }
      .photo { height: 100%; overflow: hidden; }
      .photo img { width: 100%; height: 100%; object-fit: cover; }
      .num { font-family: var(--font-heading); font-size: var(--text-xl); color: var(--accent); width: 72px; flex: none; }
      .entry { display: flex; gap: 24px; padding: 22px 0; border-top: 1px solid var(--hairline); }
    </style>

    <section class="slide">
      <div class="bleed"><img src="https://images.unsplash.com/photo-1507525428034-b723cf961d3e?w=1600&amp;q=80" alt="A calm beach at dawn"></div>
      <div class="scrim"></div>
      <div class="over stack gap-sm">
        <div class="eyebrow">A field guide · Issue 04</div>
        <h1 class="giant">The Quiet Coast</h1>
      </div>
    </section>

    <section class="slide pad center">
      <p class="statement w-lg">The best beaches are the ones you reach <em>on foot</em>, after the road gives up.</p>
    </section>

    <section class="slide split">
      <div class="photo"><img src="https://images.unsplash.com/photo-1507525428034-b723cf961d3e?w=1600&amp;q=80" alt="Shoreline"></div>
      <div class="pad stack gap-lg middle">
        <div class="eyebrow">Getting there</div>
        <h2 class="title">Leave before the light</h2>
        <p class="lead">Park at the last turnout and follow the dune path south. The tide is lowest an hour after sunrise in late summer.</p>
        <div class="row gap-sm"><span class="pill">2.4 km</span><span class="pill">Easy</span><span class="pill">Low tide</span></div>
      </div>
    </section>

    <section class="slide pad stack gap-lg">
      <h2 class="title">What to bring</h2>
      <div class="stack" style="gap: 0;">
        <div class="entry"><div class="num">01</div><div class="stack gap-xs"><div class="bold big">Layers</div><div class="muted">Mornings are cold until the fog lifts.</div></div></div>
        <div class="entry"><div class="num">02</div><div class="stack gap-xs"><div class="bold big">Water</div><div class="muted">There is none past the parking lot.</div></div></div>
        <div class="entry"><div class="num">03</div><div class="stack gap-xs"><div class="bold big">Patience</div><div class="muted">The seals arrive when the beach is quiet.</div></div></div>
      </div>
    </section>
    """#

    static let all: [(name: String, source: String)] = [("pitch", pitch), ("technical", technical), ("editorial", editorial)]
}
