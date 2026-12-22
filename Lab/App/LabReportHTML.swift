//
//  LabReportHTML.swift
//
//  The report as one self-contained HTML file: inline CSS, pictures as data URIs, nothing from the network (the content
//  security policy says so), readable with JavaScript off. The one small script opens the transcript for printing. Looks
//  follow DESIGN.md's site tokens; print is A4. Every word from a person or a machine goes through `escape`. Pure; tested.
//
import Foundation

enum LabReportHTML {
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }

    static func build(_ report: LabReport) -> String {
        var meta = [("Date", report.date)]
        if report.durationMs > 0 { meta.append(("Recorded", LabReportRules.duration(report.durationMs))) }
        if report.takes.count > 1 { meta.append(("Takes", "\(report.takes.count)")) }
        if !report.testers.isEmpty { meta.append((report.testers.count == 1 ? "Tester" : "Testers", report.testers.joined(separator: ", "))) }

        var body = """
        <header class="top">
        <p class="eyebrow">Session report</p>
        <h1>\(escape(report.title))</h1>
        <dl class="meta">\(meta.map { "<div><dt>\($0.0)</dt><dd>\(escape($0.1))</dd></div>" }.joined())</dl>
        </header>

        """
        if report.takes.isEmpty { body += "<p class=\"empty\">Nothing was recorded in this session.</p>\n" }
        for take in report.takes { body += section(take) }
        body += "<footer>Made with <strong>Greenroom Lab</strong>. Typed and clipboard text are not logged. Screen pictures show whatever was on the screen.</footer>\n"

        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light">
        <title>\(escape(report.title)) report</title>
        <style>
        \(css)
        </style>
        </head>
        <body>
        <main>
        \(body)</main>
        <script>\(script)</script>
        </body>
        </html>

        """
    }

    // MARK: A take

    private static func section(_ take: LabReportTake) -> String {
        var facts: [String] = []
        if !take.time.isEmpty { facts.append("Started \(take.time)") }
        if take.durationMs > 0 { facts.append(LabReportRules.duration(take.durationMs)) }
        facts.append(take.machines.count == 1 ? "1 machine" : "\(take.machines.count) machines")

        var out = """
        <section class="take">
        <div class="take-head"><h2>\(escape(take.title))</h2><p>\(escape(facts.joined(separator: " \u{00B7} ")))</p></div>
        \(strip(take.counts, tags: take.noteGroups.filter { $0.tag != nil }))

        """
        if take.machines.count > 1 { out += machineTable(take.machines) }

        var number = 0
        func eyebrow(_ name: String) -> String {
            number += 1
            return "<h3 class=\"eyebrow\">\(String(format: "%02d", number)) \u{00B7} \(name)</h3>\n"
        }

        out += "<div class=\"block\">\n" + eyebrow("Notes")
        if take.notes.isEmpty { out += "<p class=\"empty\">No notes were written in this take.</p>\n" }
        else if take.notes.allSatisfy({ $0.mark == nil }) { out += "<ol class=\"notes\">\n" + take.notes.map(note).joined() + "</ol>\n" }
        else {
            for g in take.noteGroups {
                out += "<div class=\"tagged\"><h4>\(g.tag.map(dot) ?? "")\(escape(g.name)) <span>\(g.notes.count)</span></h4>\n"
                out += "<ol class=\"notes\">\n" + g.notes.map(note).joined() + "</ol></div>\n"
            }
        }
        out += "</div>\n"

        let mapped = take.machines.filter { $0.clickMap != nil || $0.pointerMap != nil }
        if !mapped.isEmpty {
            out += "<div class=\"block\">\n" + eyebrow("Heatmaps")
            out += "<p class=\"hint\">Where each tester clicked and where the pointer rested, over the whole take. <span class=\"key\">Less <i></i> More</span></p>\n"
            for m in mapped {
                if take.machines.count > 1 { out += "<h4>\(who(m))</h4>\n" }
                out += "<div class=\"maps\">" + figure(m.clickMap, "Clicks", who: m.tester) + figure(m.pointerMap, "Pointer", who: m.tester) + "</div>\n"
            }
            out += "</div>\n"
        }

        let logged = take.machines.filter { !$0.moments.isEmpty }
        if !logged.isEmpty {
            out += "<div class=\"block\">\n" + eyebrow("Moments")
            for m in logged {
                if take.machines.count > 1 { out += "<h4>\(who(m))</h4>\n" }
                out += "<div class=\"groups\">"
                for g in m.moments {
                    out += "<div class=\"group\(g.group == .problem ? " problem" : "")\"><h5>\(escape(g.group.title)) <span>\(g.moments.count)</span></h5><ul>\n"
                    out += g.moments.map { "<li><time>\(clock($0.ms))</time><span>\(escape($0.text))</span></li>\n" }.joined()
                    out += "</ul></div>\n"
                }
                out += "</div>\n"
            }
            out += "</div>\n"
        }

        if !take.transcript.isEmpty {
            out += "<div class=\"block\">\n" + eyebrow("Transcript")
            out += "<details><summary>Show the transcript <span>\(take.transcript.count) lines</span></summary><ul class=\"transcript\">\n"
            out += take.transcript.map {
                "<li><time>\(clock($0.startMs))</time><b>\(escape($0.speaker))</b><span>\(escape($0.text))</span></li>\n"
            }.joined()
            out += "</ul></details>\n</div>\n"
        }
        return out + "</section>\n"
    }

    private static func dot(_ tag: LabTag) -> String { "<i class=\"dot \(tag.rawValue)\"></i>" }

    private static func strip(_ c: LabReportCounts, tags: [LabReportNoteGroup]) -> String {
        let tiles: [(Int, String, String, Bool)] = [
            (c.notes, "Note", "Notes", false), (c.takeovers, "Control takeover", "Control takeovers", false),
            (c.talkBacks, "Talk-back", "Talk-backs", false), (c.problems, "Problem", "Problems", c.problems > 0),
            (c.clicks, "Click", "Clicks", false),
        ]
        return "<ul class=\"strip\">" + tiles.map { n, one, many, warn in
            "<li\(warn ? " class=\"warn\"" : "")><strong>\(n)</strong><span>\(n == 1 ? one : many)</span></li>"
        }.joined() + (tags.isEmpty ? "" : "<li class=\"tags\">" + tags.map {
            "<span>\($0.tag.map(dot) ?? "")\(escape($0.name)) <b>\($0.notes.count)</b></span>"
        }.joined() + "</li>") + "</ul>"
    }

    private static func machineTable(_ machines: [LabReportMachine]) -> String {
        var out = "<table><thead><tr><th>Tester</th><th>Machine</th><th>Takeovers</th><th>Talk-backs</th><th>Problems</th><th>Clicks</th></tr></thead><tbody>\n"
        for m in machines {
            let c = m.counts
            out += "<tr><td>\(escape(m.tester))</td><td>\(escape(m.name))</td><td>\(c.takeovers)</td><td>\(c.talkBacks)</td>"
            out += "<td\(c.problems > 0 ? " class=\"warn\"" : "")>\(c.problems)</td><td>\(c.clicks)</td></tr>\n"
        }
        return out + "</tbody></table>\n"
    }

    private static func note(_ n: LabReportNote) -> String {
        var out = "<li><div class=\"when\"><time>\(clock(n.ms))</time>"
        if let t = n.tester { out += "<span class=\"chip\">\(escape(t))</span>" }
        out += "</div><div class=\"what\">" + (n.text.isEmpty ? "<p class=\"bare\">No words added.</p>" : "<p>\(escape(n.text))</p>")
        if !n.stills.isEmpty {
            out += "<div class=\"stills\(n.stills.count > 1 ? " many" : "")\">"
            out += n.stills.map { s in
                "<figure>\(img(s.image, alt: "\(s.label)'s screen at \(clock(n.ms))"))\(n.stills.count > 1 ? "<figcaption>\(escape(s.label))</figcaption>" : "")</figure>"
            }.joined()
            out += "</div>"
        }
        return out + "</div></li>\n"
    }

    private static func figure(_ image: LabReportImage?, _ caption: String, who: String) -> String {
        guard let image else { return "" }
        return "<figure>\(img(image, alt: "\(caption) heatmap for \(who)"))<figcaption>\(caption)</figcaption></figure>"
    }

    private static func img(_ i: LabReportImage, alt: String) -> String {
        "<img src=\"data:\(i.mime);base64,\(i.data.base64EncodedString())\" width=\"\(i.width)\" height=\"\(i.height)\" alt=\"\(escape(alt))\">"
    }

    private static func who(_ m: LabReportMachine) -> String {
        escape(m.tester == m.name ? m.name : "\(m.tester) \u{00B7} \(m.name)")
    }

    private static func clock(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Looks (DESIGN.md: site tokens; lime is a fill, never text)

    private static let css = """
    :root{--brand-deep:#00401C;--brand-green:#2F6118;--lime:#78C000;--net-text:#96600A;--ink:#101828;--body:#475467;--line:#EAECF0;--soft:#F9FAFB;
      --mono:ui-monospace,"SF Mono",Menlo,monospace}
    *{box-sizing:border-box;margin:0;padding:0}
    body{background:#fff;color:var(--body);font:16px/1.6 -apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI",Roboto,Helvetica,Arial,sans-serif;
      -webkit-print-color-adjust:exact;print-color-adjust:exact}
    main{max-width:940px;margin:0 auto;padding:48px 24px 64px}
    h1,h2,h4,h5{color:var(--ink)}
    h1{font-size:clamp(30px,4.6vw,46px);font-weight:800;letter-spacing:-.025em;line-height:1.1;overflow-wrap:anywhere}
    h2{font-size:clamp(24px,3.2vw,32px);font-weight:800;letter-spacing:-.02em;line-height:1.15}
    h4{font-size:16px;margin:24px 0 8px}
    h5{font-size:13px;font-weight:700;margin-bottom:4px}
    h5 span,summary span{font-weight:500;color:var(--body);margin-left:4px}
    .eyebrow{font:600 12px/1.4 var(--mono);text-transform:uppercase;letter-spacing:.08em;color:var(--brand-green)}
    .top .eyebrow{margin-bottom:12px}
    .meta{display:flex;flex-wrap:wrap;gap:12px 32px;margin-top:20px}
    dt{font:600 11px/1.4 var(--mono);text-transform:uppercase;letter-spacing:.08em}
    dd{color:var(--ink);font-size:14.5px;font-weight:600;overflow-wrap:anywhere}
    .take{margin-top:56px;border-top:1px solid var(--line);padding-top:32px}
    .take-head{display:flex;flex-wrap:wrap;align-items:baseline;gap:4px 16px;margin-bottom:16px}
    .take-head p{font-size:14.5px}
    .strip{display:grid;grid-template-columns:repeat(5,1fr);list-style:none;border:1px solid var(--line);border-radius:14px;overflow:hidden}
    .strip li{padding:16px;border-left:1px solid var(--line);background:var(--soft)}
    .strip li:first-child{border-left:0}
    .strip strong{display:block;color:var(--ink);font-size:28px;font-weight:800;line-height:1.1;font-variant-numeric:tabular-nums}
    .strip span{font-size:12.5px;line-height:1.4;display:block;margin-top:4px}
    .warn,.warn strong,.strip li.warn strong{color:var(--net-text)}
    table{width:100%;border-collapse:collapse;margin-top:16px;font-size:14.5px}
    th,td{text-align:left;padding:8px 12px 8px 0;border-bottom:1px solid var(--line);vertical-align:top}
    th{font-size:12.5px;font-weight:600}
    td{color:var(--ink);font-variant-numeric:tabular-nums}
    td.warn{color:var(--net-text);font-weight:700}
    .strip li.tags{grid-column:1/-1;display:flex;flex-wrap:wrap;gap:8px 24px;border-left:0;border-top:1px solid var(--line);padding:12px 16px}
    .strip li.tags span{display:inline;margin:0;font-size:14.5px;color:var(--ink)}
    .strip li.tags b{font-weight:800;margin-left:2px;font-variant-numeric:tabular-nums}
    .dot{display:inline-block;width:8px;height:8px;border-radius:999px;margin-right:8px;background:#98A2B3}
    .dot.confused{background:#B9770E}.dot.bug{background:#B42318}.dot.quote{background:var(--ink)}.dot.delight{background:var(--brand-green)}
    .tagged h4{margin:0 0 12px}
    .tagged+.tagged h4{margin-top:24px}
    .tagged h4 span{font-weight:500;color:var(--body);margin-left:4px}
    .what p.bare{color:var(--body)}
    .block{margin-top:40px}
    .block>.eyebrow{border-bottom:1px solid var(--line);padding-bottom:8px;margin-bottom:16px}
    .hint,.empty{font-size:14.5px;margin-bottom:12px}
    ol,ul{list-style:none}
    .notes>li{display:grid;grid-template-columns:96px 1fr;gap:16px;padding:16px 0;border-bottom:1px solid var(--line)}
    .notes>li:first-child{padding-top:0}
    .notes>li:last-child{border-bottom:0}
    time{font:500 13px/1.9 var(--mono);color:var(--body);font-variant-numeric:tabular-nums}
    .when{display:flex;flex-direction:column;align-items:flex-start;gap:4px}
    .chip{font-size:12px;font-weight:600;color:var(--brand-green);background:#EEF5E6;border-radius:999px;padding:1px 8px;max-width:100%;overflow-wrap:anywhere}
    .what{min-width:0}
    .what p{color:var(--ink);white-space:pre-wrap;overflow-wrap:anywhere}
    img{display:block;max-width:100%;height:auto;border:1px solid var(--line);border-radius:10px}
    .stills{margin-top:12px;max-width:520px}
    .stills.many{display:grid;grid-template-columns:repeat(2,1fr);gap:12px;max-width:none}
    figcaption{font-size:12.5px;font-weight:600;margin-top:4px}
    .key{white-space:nowrap;font-size:12.5px;margin-left:8px}
    .key i{display:inline-block;width:64px;height:8px;border-radius:999px;margin:0 4px;background:linear-gradient(90deg,#5B2A86,#D6457A,#FF8C5A,#FFE2B2)}
    .maps{display:grid;grid-template-columns:repeat(2,1fr);gap:16px}
    .groups{columns:2;column-gap:32px}
    .group{margin-bottom:16px;break-inside:avoid}
    .group li{display:grid;grid-template-columns:48px 1fr;gap:12px;font-size:14.5px;color:var(--ink);padding:2px 0;overflow-wrap:anywhere}
    .group li span{min-width:0}
    .group.problem h5,.group.problem li span{color:var(--net-text)}
    details{border:1px solid var(--line);border-radius:14px;padding:12px 16px}
    summary{cursor:pointer;color:var(--brand-green);font-weight:600}
    .transcript{margin-top:12px;border-top:1px solid var(--line);padding-top:8px}
    .transcript li{display:grid;grid-template-columns:80px 112px 1fr;gap:12px;font-size:14.5px;padding:4px 0}
    .transcript b{color:var(--ink);font-weight:600;overflow-wrap:anywhere}
    .transcript span{color:var(--ink);overflow-wrap:anywhere;min-width:0}
    footer{margin-top:64px;border-top:1px solid var(--line);padding-top:16px;font-size:12.5px}
    footer strong{color:var(--brand-deep)}
    @media (max-width:640px){
      .strip{grid-template-columns:repeat(2,1fr)}
      .strip li{border-top:1px solid var(--line)}
      .maps,.stills.many{grid-template-columns:1fr}
      .groups{columns:1}
      .notes>li{grid-template-columns:56px 1fr;gap:12px}
      .transcript li{grid-template-columns:56px 1fr}
      .transcript li span{grid-column:2}
      table{font-size:12.5px}
    }
    @page{size:A4;margin:14mm}
    @media print{
      body{font-size:10.5pt}
      main{max-width:none;padding:0}
      h1{font-size:24pt}h2{font-size:17pt}
      .take{break-before:page;margin-top:0;border-top:0;padding-top:0}
      .take:first-of-type{break-before:auto;margin-top:24px;border-top:1px solid var(--line);padding-top:16px}
      .block{margin-top:24px}
      .strip,.notes>li,figure,.maps,tr,.group li,.transcript li{break-inside:avoid}
      h2,h3,h4,h5,.take-head,.hint,summary{break-after:avoid}
      .strip li.tags{break-inside:avoid}
      .stills{max-width:105mm}.stills.many{max-width:none}
      details{border:0;padding:0}
      summary{display:none}
      .transcript{border-top:0;margin-top:0;padding-top:0}
    }
    """

    private static let script = "var o=[];addEventListener('beforeprint',function(){o=[].filter.call(document.querySelectorAll('details'),function(d){return !d.open});o.forEach(function(d){d.open=true})});addEventListener('afterprint',function(){o.forEach(function(d){d.open=false})})"
}
