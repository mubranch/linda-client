/// Replies as models wrote them (NemoChonk, in chats of 21–23 Dec 2026), for `ReplyRenderTests`.
enum ReplySamples {
    static let all: [(String, String)] = [
        ("mountains", mountains), ("report", report), ("sourdough", sourdough), ("guide", guide), ("summary", summary),
        ("steps", steps), ("heatpump", heatpump),
    ]

    /// "Tallest Mountains": bold in every item, and a hard break inside each.
    static let mountains = """
    By elevation above sea level, the three tallest mountains are:

    1. **Mount Everest — 8,849 m (29,032 ft)**\u{20}\u{20}
       Located in the Himalayas on the **Nepal–China (Tibet Autonomous Region) border**. Height and location confirmed by [Wikipedia](https://en.wikipedia.org/wiki/List_of_highest_mountains_on_Earth) and [Britannica](https://www.britannica.com/place/Mount-Everest).

    2. **K2 — 8,611 m (28,251 ft)**\u{20}\u{20}
       Located in the Karakoram Range on the **Pakistan–China border** in the disputed Kashmir region. Confirmed by [Wikipedia](https://en.wikipedia.org/wiki/List_of_highest_mountains_on_Earth) and [Britannica](https://www.britannica.com/place/K2).

    3. **Kangchenjunga — 8,586 m (28,169 ft)**\u{20}\u{20}
       Located in the Himalayas on the **Nepal–India (Sikkim) border**. Confirmed by [Wikipedia](https://en.wikipedia.org/wiki/List_of_highest_mountains_on_Earth), [Thomas Cook](https://www.thomascook.in/blog/) and [Wikipedia’s Kangchenjunga article](https://en.wikipedia.org/wiki/Kangchenjunga).
    """

    /// "Home battery research options": headings over short sections, bold lead-ins and bold figures.
    static let report = """
    The FranklinWH research is complete and reconciled with the main deliverables.

    ### Research file
    - **Path:** `/home/user/delegtest/research/topic3_franklin.csv`
    - Contains **38 data rows** with the exact required seven-column schema and no empty required fields.
    - It matches the 38 FranklinWH rows in `facts.csv` exactly; `facts.csv` remains unchanged at **282 rows**.

    ### Key findings
    - **Usable capacity:** 15 kWh AC.
    - **Power:** 10 kW continuous discharge, 8 kW continuous charge, 15 kW peak for 10 seconds, and 25 kW transient for 1 second.
    - **Round-trip efficiency:** 90%, under the datasheet’s stated beginning-of-life test conditions.
    - **Warranty:** 15 years or 60 MWh throughput; NRG’s conflicting 12-year statement is preserved.
    - **Cost basis used:** approximately **$19,000 median installed when added to existing solar**, with a published middle range of **$16,000–$19,600**. Other installer estimates remain preserved as conflicting or alternative figures.

    Principal sources:
    - [FranklinWH datasheet](https://www.franklinwh.com/document/download/apower-2-datasheet)
    - [FranklinWH product page](https://www.franklinwh.com/products/apower2-home-battery-backup/)
    - [EnergySage review](https://www.energysage.com/energy-storage/best-home-batteries/franklinwh-apower-review/)

    ### Verification and audit
    I reopened the principal sources and found support for the report’s headline specifications, whole-home backup claim, and cost basis. `payback.py` reran successfully with unchanged results. The existing Linda document and 10-slide deck remain consistent, so **no edits were required**.

    The earlier independent audit reopened **12 sampled rows across all six topics**; all 12 were supported as written. The other 270 rows were not independently reopened.

    ### Remaining uncertainties
    - No government or utility source was found for FranklinWH installed cost.
    - A separate FranklinWH warranty PDF was not located; terms come from the datasheet and third-party reviews.
    - Payback results remain screening estimates dependent on cycling, tariff, export-credit, and cost assumptions.
    """

    /// "Why does my sourdough loaf come out dense…": a bold opener, bold lead-ins, a bold "Fix:".
    static let sourdough = """
    Most likely, it was **underproofed and sliced too soon**.

    - **Cold proofing only slows fermentation.** If bulk fermentation was too short, the dough enters the oven with too little gas and a weak structure.
    - **A gummy center usually means underbaking or cutting hot.** Bake until deeply browned and about **96–99°C inside**, then cool for at least **2 hours** before slicing.
    - **Too much water or weak gluten** can also create a dense crumb.

    **Fix:** bulk ferment until the dough is visibly risen and airy, then shape and refrigerate overnight.
    """

    /// "Markdown Pour-Over Guide": a title, bold lines standing in for headings, lists, tasks, a quote, a table, code.
    static let guide = """
    # Pour-Over Coffee: A Simple Brew Guide

    Pour-over brewing gives you control over flavor and strength. Start with fresh coffee, filtered water just off the boil, and a consistent medium-fine grind.

    **You’ll need:**
    - A pour-over dripper and paper filter
    - Freshly roasted coffee beans
    - A kettle and a scale
    - A grinder

    **Steps:**
    1. Rinse the paper filter with hot water and discard the rinse water.
    2. Add the ground coffee to the filter and level the bed.
    3. Bloom the coffee with twice its weight in water; wait 30–45 seconds.
    4. Pour the remaining water slowly in circles, avoiding the filter edges.
    5. Let the coffee drain, then serve and enjoy.

    - [ ] Fresh coffee and filtered water ready
    - [ ] Scale and kettle set up
    - [ ] Filter rinsed

    > **Tip:** If the coffee tastes sour, try a finer grind or slightly hotter water. If it tastes bitter, try a coarser grind.

    | Grind size | Texture | Best for |
    |---|---|---|
    | Coarse | Like sea salt | French press |
    | Medium-fine | Like table salt | Pour-over |
    | Fine | Like powdered sugar | Espresso |

    ```python
    def water_for_dose(dose_g, ratio=16):
        return dose_g * ratio
    ```
    """

    /// "Home battery research options", the final answer: bold lead-ins on long paragraphs, bold figures throughout.
    static let summary = """
    Completed the research and deliverables as of **December 23, 2026**.

    - **Linda decision document:** `home-battery-decision` — 2,186 words, with the recommendation, comparison table, incentives, metering method, payback results, risks, and 28 numbered sources.
    - **Linda deck:** `home-battery-decision-deck` — 10 slides with speaker notes and the recommendation on slide 2.
    - **Terminal deliverables displayed:** `decision_document.md`, `facts.csv`, `payback.py`, `payback_results.json`, and `payback_run.log` under `~/delegtest/research/`.

    The report recommends the **Tesla Powerwall 3** as the screening choice, with modeled installed paybacks of **10.02 years in California** and **16.14 years in Colorado**. Verification confirmed the exact seven-column `facts.csv` schema with 282 data rows, successful payback-script execution, independent arithmetic checks for all four options, and no deck figures missing from the report.

    **Post-draft audit:** A fresh sub-agent reopened sources for rows **2, 12, 21, 36, 56, 71, 97, 140, 254, 259, 169, and 198**, spanning all six topics. **All 12 rows were supported as written; no failures required correction.** Only those 12 rows were independently reopened; the other 270 rows were not.

    **Unverified items:** DIY installed cost and integration components, including labor, transfer equipment, permits, and wiring; sourced system-level DIY round-trip efficiency; dedicated §48E rate and adder details.
    """

    /// Not from a chat: shapes models often write that the samples above lack (an item's paragraph after a blank
    /// line, a nested list, text wrapped onto several lines, headings of two levels, one after code).
    static let steps = """
    ## Setting it up

    Install the tool first,
    then check that it runs
    before changing any settings.

    1. **Install the package**

       Run the installer and accept the defaults. It adds a command to your shell.

    2. **Check the version**

       It should print 2.4 or later:
       - on macOS, in Terminal
       - on Windows, in PowerShell

    3. **Open the settings file** and set the region.

    ```sh
    tool --version
    ```

    ### If it fails
    Reinstall, then run the check again.
    """

    /// A live reply of 23 Dec: a table whose cost column is marked right-aligned but holds phrases.
    static let heatpump = """
    Treat the dollar figures as planning ranges of $2,000–$4,000 and confirm them with local quotes over the next 10-15 days.

    ## Cost

    | Option | Typical upfront cost | Operating cost and features | Best fit | Life |
    |---|---:|---|---|---:|
    | Gas furnace | About $3,000–$6,000 installed | Depends on natural gas prices; no cooling unless paired with AC | Replacing an existing gas system | 15 years |
    | Cold-climate heat pump | About $8,000–$15,000 installed, plus possible electrical or duct work | Often cheaper to run because it moves heat rather than creating it; includes cooling | New systems or furnace replacements where cooling is wanted | 12 years |
    | Dual-fuel system | About $10,000–$18,000 installed | Uses the heat pump most of the time and the gas furnace during extreme cold | Homes wanting heat-pump efficiency with gas backup | 15 years |

    ## Comfort

    Denver winters regularly drop below freezing, so choose a cold-climate heat pump rated for at least −13°F.

    ## Example

    ```python
    def water_for_dose(dose_g, ratio=16):
        return dose_g * ratio
    ```
    """
}
