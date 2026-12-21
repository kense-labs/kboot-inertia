// KBoot Inertia — Pure-K Server-Driven SPA Protocol Adapter (versioned responses, partial reloads, shared props).
// Handles X-Inertia JSON negotiation, X-Inertia-Version 409 hard reload, partial prop filtering,
// shared props, and initial HTML SPA shell rendering with escaped data-page payload.

namespace kboot_inertia;

import std;
import json;
import kboot_ddd;
import kboot_http;
import kboot_validation;

struct PropEntry {
    key: u8[..63] = "",
    json_off: i64 = 0,
    json_len: i64 = 0,
}

root struct InertiaPage {
    component: u8[..127] = "",
    url: u8[..511] = "/",
    version: u8[..63] = "1",
    title: u8[..127] = "KSpace",
    props: PropEntry[>..<] = [],
    arena: u8[>..] = [],
}

fn page_init(p: InertiaPage&, component: const u8[:], url: const u8[:], version: const u8[:]) {
    p.component = kboot_ddd::clip(component, 127);
    p.url = kboot_ddd::clip(url, 511);
    p.version = kboot_ddd::clip(version, 63);
    p.title = "KSpace";
    p.props.clear();
    p.arena.clear();
}

fn page_prop_raw(p: InertiaPage&, key: const u8[:], raw_json: const u8[:]) {
    if key.len == 0 || key.len > 63 { return; }
    let k = kboot_ddd::clip(key, 63);
    let safe = if kboot_ddd::is_valid_json_value(raw_json) { raw_json } else { "null" };
    let off = p.arena.len;
    p.arena.append(safe);
    for i in p.props.len {
        if p.props[i].key[..] == k {
            p.props[i].json_off = off;
            p.props[i].json_len = safe.len;
            return;
        }
    }
    p.props.push(PropEntry { key: k, json_off: off, json_len: safe.len });
}

fn page_prop_str(p: InertiaPage&, key: const u8[:], val: const u8[:]) {
    var encoded: u8[>..] = [];
    json::format_string(encoded, val);
    page_prop_raw(p, key, encoded[..]);
}

fn page_prop_int(p: InertiaPage&, key: const u8[:], val: i64) {
    var encoded: u8[>..] = [];
    json::format_int(encoded, val);
    page_prop_raw(p, key, encoded[..]);
}

fn page_prop_bool(p: InertiaPage&, key: const u8[:], val: bool) {
    page_prop_raw(p, key, if val { "true" } else { "false" });
}

// Attach a kboot_validation::ValidationBag as Inertia's standard `errors` prop object.
fn page_with_validation_errors(p: InertiaPage&, bag: const kboot_validation::ValidationBag&) {
    var obj: u8[>..] = [];
    obj.push('{');
    var first = true;
    for i in bag.errors.len {
        let e = bag.errors[i];
        var dup = false;
        for j in i {
            if bag.errors[j].field[..] == e.field[..] { dup = true; break; }
        }
        if dup { continue; }
        if !first { obj.push(','); }
        first = false;
        json::format_key(obj, e.field[..]);
        json::format_string(obj, e.message[..]);
    }
    obj.push('}');
    page_prop_raw(p, "errors", obj[..]);
}

fn in_partial_list(csv: const u8[:], key: const u8[:]) -> bool {
    if key.len == 0 { return false; }
    var pos: i64 = 0;
    while pos <= csv.len {
        let comma = find(csv[pos..], ",");
        let end = if comma < 0 { csv.len } else { pos + comma };
        let tok = trim(csv[pos..end]);
        if tok.len > 0 && tok == key { return true; }
        if comma < 0 { break; }
        pos = end + 1;
    }
    return false;
}

checkfree fn is_safe_inertia_location(url: const u8[:]) -> bool {
    guard url.len > 0 && url[0] == '/' else { return false; }
    if url.len >= 2 && (url[1] == '/' || url[1] == '\\') { return false; }
    for i in 0..url.len {
        let c = url[i];
        if c <= 32 || c == 127 { return false; }
    }
    return true;
}

fn html_escape_attr(src: const u8[:], out: u8[>..]&) {
    for c in src {
        if c == '&' { out.append("&amp;"); }
        else if c == '"' { out.append("&quot;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else if c == '\'' { out.append("&#39;"); }
        else { out.push(c); }
    }
}

fn render_page_json_filtered(p: const InertiaPage&, partial_only: const u8[:],
                             partial_except: const u8[:], out: u8[>..]&) {
    out.append("{\"component\":");
    json::format_string(out, p.component[..]);
    out.append(",\"props\":{");
    var first = true;
    for i in p.props.len {
        let pr = p.props[i];
        let is_errors = pr.key[..] == "errors";
        if !is_errors {
            if partial_only.len > 0 && !in_partial_list(partial_only, pr.key[..]) {
                continue;
            }
            if partial_except.len > 0 && in_partial_list(partial_except, pr.key[..]) {
                continue;
            }
        }
        if !first { out.push(','); }
        first = false;
        json::format_key(out, pr.key[..]);
        out.append(p.arena[pr.json_off..pr.json_off + pr.json_len]);
    }
    out.append("},\"url\":");
    json::format_string(out, p.url[..]);
    out.append(",\"version\":");
    json::format_string(out, p.version[..]);
    out.push('}');
}

fn render_page_json(p: const InertiaPage&, partial_only: const u8[:], out: u8[>..]&) {
    render_page_json_filtered(p, partial_only, "", out);
}

// Respond to an Async-First HTTP request using the Inertia.js v2 protocol:
// - If `X-Inertia: true` and `GET` with mismatched `X-Inertia-Version` -> 409 + `X-Inertia-Location`
// - If `X-Inertia: true` -> 200 JSON page object (respecting Partial-Data & Partial-Except) + `X-Inertia: true` + `Vary: X-Inertia`
// - Otherwise -> 200 HTML shell `<div id="app" data-page="..."></div>`
fn render(req: const kboot_http::Request&, resp: kboot_http::Response&, p: const InertiaPage&) {
    let is_inertia = kboot_http::eq_fold(trim(kboot_http::header(req, "X-Inertia")), "true");
    let _ = resp.header("Vary", "X-Inertia, X-Inertia-Version, X-Inertia-Partial-Component, X-Inertia-Partial-Data, X-Inertia-Partial-Except");

    if is_inertia {
        let client_ver = trim(kboot_http::header(req, "X-Inertia-Version"));
        if kboot_http::eq_fold(req.method[..req.method_len], "GET") && p.version.len > 0 && client_ver != p.version[..] {
            let safe_loc = if is_safe_inertia_location(p.url[..]) { p.url[..] } else { "/" };
            let _ = resp.header("X-Inertia-Location", safe_loc).empty(409);
            return;
        }
        let partial_comp = trim(kboot_http::header(req, "X-Inertia-Partial-Component"));
        let partial_match = p.component.len > 0 && partial_comp == p.component[..];
        let partial_data = if partial_match { trim(kboot_http::header(req, "X-Inertia-Partial-Data")) } else { "" };
        let partial_except = if partial_match { trim(kboot_http::header(req, "X-Inertia-Partial-Except")) } else { "" };
        var payload: u8[>..] = [];
        render_page_json_filtered(p, partial_data, partial_except, payload);
        let _ = resp.header("X-Inertia", "true").json(200, payload[..]);
        return;
    }

    var payload: u8[>..] = [];
    render_page_json(p, "", payload);
    var escaped: u8[>..] = [];
    html_escape_attr(payload[..], escaped);
    var escaped_title: u8[>..] = [];
    html_escape_attr(p.title[..], escaped_title);

    var html: u8[>..] = [];
    format(html,
        "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>",
        escaped_title[..],
        "</title></head><body><div id=\"app\" data-page=\"",
        escaped[..],
        "\"></div></body></html>");
    let _ = resp.html(200, html[..]);
}

// Sync overload (`kboot_http::RequestSync` / `kboot_http::ResponseSync`)
fn render(req: const kboot_http::RequestSync&, resp: kboot_http::ResponseSync&, p: const InertiaPage&) {
    let is_inertia = kboot_http::eq_fold(trim(kboot_http::req_header(req, "X-Inertia")), "true");
    kboot_http::resp_append_vary(resp, "X-Inertia");
    kboot_http::resp_append_vary(resp, "X-Inertia-Version");
    kboot_http::resp_append_vary(resp, "X-Inertia-Partial-Component");
    kboot_http::resp_append_vary(resp, "X-Inertia-Partial-Data");
    kboot_http::resp_append_vary(resp, "X-Inertia-Partial-Except");

    if is_inertia {
        let client_ver = trim(kboot_http::req_header(req, "X-Inertia-Version"));
        if kboot_http::eq_fold(req.method[..], "GET") && p.version.len > 0 && client_ver != p.version[..] {
            let safe_loc = if is_safe_inertia_location(p.url[..]) { p.url[..] } else { "/" };
            kboot_http::resp_set_header(resp, "X-Inertia-Location", safe_loc);
            kboot_http::resp_empty(resp, 409);
            return;
        }
        let partial_comp = trim(kboot_http::req_header(req, "X-Inertia-Partial-Component"));
        let partial_match = p.component.len > 0 && partial_comp == p.component[..];
        let partial_data = if partial_match { trim(kboot_http::req_header(req, "X-Inertia-Partial-Data")) } else { "" };
        let partial_except = if partial_match { trim(kboot_http::req_header(req, "X-Inertia-Partial-Except")) } else { "" };
        var payload: u8[>..] = [];
        render_page_json_filtered(p, partial_data, partial_except, payload);
        kboot_http::resp_set_header(resp, "X-Inertia", "true");
        kboot_http::resp_json(resp, 200, payload[..]);
        return;
    }

    // Initial full HTML document response
    var payload: u8[>..] = [];
    render_page_json(p, "", payload);
    var escaped: u8[>..] = [];
    html_escape_attr(payload[..], escaped);
    var escaped_title: u8[>..] = [];
    html_escape_attr(p.title[..], escaped_title);

    var html: u8[>..] = [];
    format(html,
        "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>",
        escaped_title[..],
        "</title></head><body><div id=\"app\" data-page=\"",
        escaped[..],
        "\"></div></body></html>");
    kboot_http::resp_html(resp, 200, html[..]);
}

// ---------------------------------------------------------------------------
// Fluent UFCS Chaining API on `InertiaPage&`
// ---------------------------------------------------------------------------

fn init(p: InertiaPage&, component: const u8[:], url: const u8[:], version: const u8[:]) -> InertiaPage& {
    page_init(p, component, url, version);
    return p;
}

fn with_title(p: InertiaPage&, t: const u8[:]) -> InertiaPage& {
    p.title = kboot_ddd::clip(t, 127);
    return p;
}

fn prop_raw(p: InertiaPage&, key: const u8[:], raw_json: const u8[:]) -> InertiaPage& {
    page_prop_raw(p, key, raw_json);
    return p;
}

fn prop_str(p: InertiaPage&, key: const u8[:], val: const u8[:]) -> InertiaPage& {
    page_prop_str(p, key, val);
    return p;
}

fn prop_int(p: InertiaPage&, key: const u8[:], val: i64) -> InertiaPage& {
    page_prop_int(p, key, val);
    return p;
}

fn prop_bool(p: InertiaPage&, key: const u8[:], val: bool) -> InertiaPage& {
    page_prop_bool(p, key, val);
    return p;
}

fn with_errors(p: InertiaPage&, bag: const kboot_validation::ValidationBag&) -> InertiaPage& {
    page_with_validation_errors(p, bag);
    return p;
}

fn render_to(p: const InertiaPage&, req: const kboot_http::Request&, resp: kboot_http::Response&) {
    render(req, resp, p);
}

fn render_to(p: const InertiaPage&, req: const kboot_http::RequestSync&, resp: kboot_http::ResponseSync&) {
    render(req, resp, p);
}
