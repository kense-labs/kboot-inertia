import std;
import kboot_inertia from "..";
import kboot_http;
import kboot_validation;

fn main() {
    var page = kboot_inertia::InertiaPage { .. };
    kboot_inertia::page_init(page, "Workspaces/Show", "/ws/kense-hq", "v2026.12");
    kboot_inertia::page_prop_str(page, "name", "Kense HQ");
    kboot_inertia::page_prop_int(page, "onlineAgents", 5);
    kboot_inertia::page_prop_raw(page, "errors", "{}");

    // 1. Standard browser GET -> HTML shell with escaped data-page
    var req1 = kboot_http::RequestSync { .. };
    var resp1 = kboot_http::ResponseSync { .. };
    kboot_inertia::render(req1, resp1, page);
    assert(resp1.status == 200);
    assert(find(resp1.body, "data-page=\"") >= 0);
    assert(find(resp1.body, "Workspaces/Show") >= 0);

    // 2. X-Inertia JSON request with matching version & partial reload!
    var req2 = kboot_http::RequestSync { .. };
    req2.headers.push(kboot_http::HeaderKV { name: "X-Inertia", value: "true" });
    req2.headers.push(kboot_http::HeaderKV { name: "X-Inertia-Version", value: "v2026.12" });
    req2.headers.push(kboot_http::HeaderKV { name: "X-Inertia-Partial-Component", value: "Workspaces/Show" });
    req2.headers.push(kboot_http::HeaderKV { name: "X-Inertia-Partial-Data", value: "onlineAgents" });
    var resp2 = kboot_http::ResponseSync { .. };
    kboot_inertia::render(req2, resp2, page);
    assert(resp2.status == 200);
    assert(find(resp2.body, "\"onlineAgents\":5") >= 0);
    assert(find(resp2.body, "\"name\"") < 0); // filtered out by partial reload!

    // 3. Stale asset version -> 409 Conflict with X-Inertia-Location
    var req3 = kboot_http::RequestSync { .. };
    req3.headers.push(kboot_http::HeaderKV { name: "X-Inertia", value: "true" });
    req3.headers.push(kboot_http::HeaderKV { name: "X-Inertia-Version", value: "v2026.01" });
    var resp3 = kboot_http::ResponseSync { .. };
    kboot_inertia::render(req3, resp3, page);
    assert(resp3.status == 409);

    // 4. XSS escaping in <title>, safe 409 X-Inertia-Location, and Vary preservation
    var xss_page = kboot_inertia::InertiaPage { .. };
    kboot_inertia::page_init(xss_page, "Sec/Test", "//evil.example/phish", "v2");
    xss_page.title = "</title><script>alert(1)</script>";
    kboot_inertia::page_prop_raw(xss_page, "bad", "{corrupt");
    var resp_xss = kboot_http::ResponseSync { .. };
    kboot_http::resp_set_header(resp_xss, "Vary", "Origin");
    kboot_inertia::render(req1, resp_xss, xss_page);
    assert(find(resp_xss.body, "<script>") < 0);
    assert(find(resp_xss.body, "&lt;script&gt;") >= 0);
    assert(find(resp_xss.body, "&quot;bad&quot;:null") >= 0);
    var saw_vary = false;
    for hi in resp_xss.headers.len {
        if resp_xss.headers[hi].name[..] == "Vary" && find(resp_xss.headers[hi].value[..], "Origin") >= 0 && find(resp_xss.headers[hi].value[..], "X-Inertia") >= 0 {
            saw_vary = true;
        }
    }
    assert(saw_vary);

    var req4 = kboot_http::RequestSync { .. };
    req4.headers.push(kboot_http::HeaderKV { name: "X-Inertia", value: "true" });
    var resp4 = kboot_http::ResponseSync { .. };
    kboot_inertia::render(req4, resp4, xss_page);
    assert(resp4.status == 409);
    var safe_loc = false;
    for hi in resp4.headers.len {
        if resp4.headers[hi].name[..] == "X-Inertia-Location" && resp4.headers[hi].value[..] == "/" {
            safe_loc = true;
        }
    }
    assert(safe_loc);

    // Pass-2 regressions: reject /\t/evil.com WHATWG redirect & emit full Inertia Vary headers
    assert(!kboot_inertia::is_safe_inertia_location("/\t/evil.example"));
    assert(!kboot_inertia::is_safe_inertia_location("/ foo"));
    assert(kboot_inertia::is_safe_inertia_location("/ws/kense-hq?tab=1"));
    var vary_full = false;
    for hi in resp2.headers.len {
        if resp2.headers[hi].name[..] == "Vary" &&
           find(resp2.headers[hi].value[..], "X-Inertia-Version") >= 0 &&
           find(resp2.headers[hi].value[..], "X-Inertia-Partial-Data") >= 0 {
            vary_full = true;
        }
    }
    assert(vary_full);

    // Pass-4 regressions: page_init resets title across reuse, empty component does not match partial reload, empty/overlong prop keys ignored
    var reused = kboot_inertia::InertiaPage { .. };
    kboot_inertia::page_init(reused, "Deals/Show", "/deals/42", "v1");
    reused.title = "Secret Deal #42";
    kboot_inertia::page_init(reused, "Home", "/", "v1");
    assert(reused.title[..] == "KSpace");
    kboot_inertia::page_prop_int(reused, "", 1);
    assert(reused.props.len == 0);
    var empty_comp = kboot_inertia::InertiaPage { .. };
    kboot_inertia::page_init(empty_comp, "", "/", "v1");
    kboot_inertia::page_prop_str(empty_comp, "user", "alice");
    kboot_inertia::page_prop_str(empty_comp, "user", "alice_updated");
    kboot_inertia::page_prop_bool(empty_comp, "active", true);
    var vbag = kboot_validation::ValidationBag { .. };
    kboot_validation::bag_add(vbag, "email", "email", "bad email");
    kboot_inertia::page_with_validation_errors(empty_comp, vbag);
    var pj_direct: u8[>..] = [];
    kboot_inertia::render_page_json(empty_comp, "", pj_direct);
    assert(find(pj_direct, "\"active\":true") >= 0 && find(pj_direct, "\"email\":\"bad email\"") >= 0);
    var req_p4 = kboot_http::RequestSync { .. };
    req_p4.headers.push(kboot_http::HeaderKV { name: "X-Inertia", value: " true " });
    req_p4.headers.push(kboot_http::HeaderKV { name: "X-Inertia-Version", value: "v1" });
    req_p4.headers.push(kboot_http::HeaderKV { name: "X-Inertia-Partial-Except", value: "user" });
    var resp_p4 = kboot_http::ResponseSync { .. };
    kboot_inertia::render(req_p4, resp_p4, empty_comp);
    assert(resp_p4.status == 200 && find(resp_p4.body, "\"user\":\"alice_updated\"") >= 0);

    // Fluent UFCS InertiaPage chaining
    var fp = kboot_inertia::InertiaPage { .. };
    var freq = kboot_http::RequestSync { .. };
    var fresp = kboot_http::ResponseSync { .. };
    fp.init("Orders/Index", "/orders", "v2")
      .with_title("Orders Console")
      .prop_str("filter", "active")
      .prop_int("total", 7)
      .prop_bool("can_create", true)
      .prop_raw("items", "[1,2]")
      .with_errors(vbag)
      .render_to(freq, fresp);
    assert(fresp.status == 200 && find(fresp.body, "Orders Console") >= 0 && find(fresp.body, "Orders/Index") >= 0);

    print("kboot_inertia tests passed");
}
