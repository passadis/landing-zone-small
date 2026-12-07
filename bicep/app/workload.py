#!/usr/bin/env python3
"""
Mini Landing Zone - demo workload
=================================
A tiny web service (Python standard library only, nothing to install) that runs on
every VM of the landing zone. The LZ_ROLE environment variable, written by
cloud-init, decides what it does:

  hub   platform endpoint behind nginx (/hub/*)   -> hub Key Vault  + hub Storage
  app   the demo web page (/ and /app/*)          -> app Key Vault  + app Storage
  data  the product API (/api/*)                  -> data Key Vault + data Storage

Every Azure call authenticates with the VM's system-assigned managed identity
(no keys or connection strings on disk) and reaches Key Vault / Storage through the
zone's private endpoints: the subnets are private, so there is no other way out.
"""

import ipaddress
import json
import os
import socket
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROLE = os.environ.get("LZ_ROLE", "app")
FLAVOR = os.environ.get("LZ_FLAVOR", "IaC")
KEY_VAULT = os.environ.get("KEY_VAULT_NAME", "")
STORAGE = os.environ.get("STORAGE_ACCOUNT", "")
CONTAINER = os.environ.get("STORAGE_CONTAINER", "")
LISTEN_ADDR = os.environ.get("LISTEN_ADDR", "0.0.0.0")
LISTEN_PORT = int(os.environ.get("LISTEN_PORT", "8080"))

KV_HOST = f"{KEY_VAULT}.vault.azure.net"
BLOB_HOST = f"{STORAGE}.blob.core.windows.net"
IMDS = "http://169.254.169.254/metadata"
STORAGE_API_VERSION = "2023-11-03"
ACCENTS = {"terraform": "#7B42BC", "bicep": "#0078D4"}

# Seed content: written to Storage by the VM itself on first use, so the IaC code
# only has to create the (empty) containers.
SEED_ANNOUNCEMENT = (
    "This sentence lives in a blob (content/site/announcement.txt) in the app spoke's "
    "storage account. Edit it in the portal and refresh the page."
)
SEED_PRODUCTS = [
    {"sku": "LZ-ESP", "name": "Hub Espresso", "price": 2.40, "stock": 42},
    {"sku": "LZ-CAP", "name": "Spoke Cappuccino", "price": 3.20, "stock": 31},
    {"sku": "LZ-FLW", "name": "Peering Flat White", "price": 3.50, "stock": 18},
    {"sku": "LZ-CBR", "name": "Private Endpoint Cold Brew", "price": 3.90, "stock": 12},
    {"sku": "LZ-CRO", "name": "Key Vault Croissant", "price": 2.10, "stock": 25},
]

_lock = threading.Lock()
_tokens = {}
_secrets = {}
_vm = {}


def now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC")


# --------------------------------------------------------------------------- Azure

def _http(url, method="GET", headers=None, body=None, timeout=5):
    request = urllib.request.Request(url, data=body, method=method, headers=headers or {})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def token(resource):
    """Access token for `resource`, issued to the VM's managed identity by IMDS."""
    cached = _tokens.get(resource)
    if cached and cached["expires_on"] - 300 > time.time():
        return cached["access_token"]
    query = urllib.parse.urlencode({"api-version": "2018-02-01", "resource": resource})
    data = json.loads(_http(f"{IMDS}/identity/oauth2/token?{query}", headers={"Metadata": "true"}))
    data["expires_on"] = int(data["expires_on"])
    _tokens[resource] = data
    return data["access_token"]


def kv_secret(name):
    """Read a Key Vault secret (cached for 60 seconds)."""
    cached = _secrets.get(name)
    if cached and cached[1] > time.time():
        return cached[0]
    url = f"https://{KV_HOST}/secrets/{name}?api-version=7.4"
    auth = {"Authorization": "Bearer " + token("https://vault.azure.net")}
    value = json.loads(_http(url, headers=auth))["value"]
    _secrets[name] = (value, time.time() + 60)
    return value


def _storage_headers(extra=None):
    headers = {
        "Authorization": "Bearer " + token("https://storage.azure.com/"),
        "x-ms-version": STORAGE_API_VERSION,
    }
    headers.update(extra or {})
    return headers


def blob_read(path):
    try:
        return _http(f"https://{BLOB_HOST}/{CONTAINER}/{path}", headers=_storage_headers())
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            return None
        raise


def blob_write(path, body, content_type):
    headers = _storage_headers({"x-ms-blob-type": "BlockBlob", "Content-Type": content_type})
    _http(f"https://{BLOB_HOST}/{CONTAINER}/{path}", method="PUT", body=body, headers=headers)


def blob_text(path, seed):
    raw = blob_read(path)
    if raw is None:
        blob_write(path, seed.encode(), "text/plain; charset=utf-8")
        return seed
    return raw.decode("utf-8-sig")


def blob_json(path, seed):
    raw = blob_read(path)
    if raw is None:
        blob_write(path, json.dumps(seed, indent=2).encode(), "application/json")
        return seed
    return json.loads(raw)


def bump_counter(path):
    with _lock:
        data = blob_json(path, {"count": 0})
        data["count"] = int(data.get("count", 0)) + 1
        data["updated"] = now()
        blob_write(path, json.dumps(data).encode(), "application/json")
        return data["count"]


def list_containers():
    xml = _http(f"https://{BLOB_HOST}/?comp=list", headers=_storage_headers())
    return [node.text for node in ET.fromstring(xml).iter("Name")]


# --------------------------------------------------------------------------- helpers

def resolve(host):
    """Show which IP the VM resolves a PaaS hostname to (private endpoint or not)."""
    try:
        ip = socket.gethostbyname(host)
    except OSError as exc:
        return {"ip": None, "private": False, "error": str(exc)}
    return {"ip": ip, "private": ipaddress.ip_address(ip).is_private}


def explain(exc):
    if isinstance(exc, urllib.error.HTTPError):
        detail = exc.read().decode(errors="replace")[:240]
        hint = ""
        if exc.code == 403:
            hint = " (role assignments for a new managed identity can take a few minutes to apply)"
        return f"HTTP {exc.code} {exc.reason}{hint}: {detail}"
    if isinstance(exc, urllib.error.URLError):
        return f"Cannot connect: {exc.reason} (check the private endpoint and private DNS zone link)"
    return f"{type(exc).__name__}: {exc}"


def check(func):
    """Run one Azure call and report it as {ok, value} or {ok, error} for the page."""
    try:
        return {"ok": True, "value": func()}
    except Exception as exc:  # noqa: BLE001 - every failure is shown to the user
        return {"ok": False, "error": explain(exc)}


def vm_info():
    if not _vm:
        try:
            data = json.loads(_http(f"{IMDS}/instance?api-version=2021-02-01", headers={"Metadata": "true"}))
            compute = data["compute"]
            _vm.update(
                name=compute["name"],
                size=compute["vmSize"],
                location=compute["location"],
                resource_group=compute["resourceGroupName"],
                private_ip=data["network"]["interface"][0]["ipv4"]["ipAddress"][0]["privateIpAddress"],
            )
        except Exception as exc:  # noqa: BLE001
            return {"name": socket.gethostname(), "error": explain(exc)}
    return dict(_vm)


def base_info():
    return {
        "role": ROLE,
        "flavor": FLAVOR,
        "time": now(),
        "vm": vm_info(),
        "key_vault": {"name": KEY_VAULT, "dns": resolve(KV_HOST)},
        "storage_account": {"name": STORAGE, "dns": resolve(BLOB_HOST)},
    }


# --------------------------------------------------------------------------- roles

def hub_info():
    info = base_info()
    info["platform_banner"] = check(lambda: kv_secret("platform-banner"))
    info["boot_diagnostics"] = check(
        lambda: [c for c in list_containers() if c.startswith("bootdiagnostics-")]
    )
    return info


def app_info():
    info = base_info()
    info["welcome_message"] = check(lambda: kv_secret("welcome-message"))
    info["announcement"] = check(lambda: blob_text("site/announcement.txt", SEED_ANNOUNCEMENT))
    info["page_views"] = check(lambda: bump_counter("stats/page-views.json"))
    return info


def data_products():
    info = base_info()
    info["dataset"] = check(lambda: kv_secret("dataset-name"))
    info["products"] = check(lambda: blob_json("catalog/products.json", SEED_PRODUCTS))
    info["api_calls"] = check(lambda: bump_counter("stats/api-calls.json"))
    return info


ROUTES = {
    "hub": {"/hub/info": hub_info},
    "app": {"/app/info": app_info},
    "data": {"/api/products": data_products},
}


class Handler(BaseHTTPRequestHandler):
    server_version = "MiniLZ/1.0"

    def do_GET(self):  # noqa: N802 - name required by BaseHTTPRequestHandler
        path = urllib.parse.urlparse(self.path).path
        if path.endswith("/health"):
            return self._send(200, {"status": "ok", "role": ROLE, "time": now()})
        if ROLE == "app" and path in ("/", "/index.html"):
            return self._send(200, render_page(), "text/html; charset=utf-8")
        handler = ROUTES.get(ROLE, {}).get(path)
        if handler:
            return self._send(200, handler())
        return self._send(404, {"error": f"{path} is not served by the {ROLE} VM"})

    def _send(self, status, payload, content_type="application/json"):
        if isinstance(payload, str):
            body = payload.encode("utf-8")
        else:
            body = json.dumps(payload, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        print(f"[{ROLE}] {self.address_string()} {fmt % args}", flush=True)


# --------------------------------------------------------------------------- page

def render_page():
    accent = ACCENTS.get(FLAVOR.lower(), "#24292f")
    return PAGE.replace("__FLAVOR__", FLAVOR).replace("__ACCENT__", accent)


PAGE = r"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Mini Landing Zone · __FLAVOR__</title>
<style>
  :root { --accent: __ACCENT__; --ok: #1a7f37; --err: #cf222e; --muted: #57606a; --line: #d0d7de; }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: "Segoe UI", system-ui, sans-serif; background: #f6f8fa; color: #1f2328; }
  header { background: var(--accent); color: #fff; padding: 24px 32px; }
  header h1 { margin: 0; font-size: 26px; }
  header p { margin: 6px 0 0; opacity: .9; }
  main { max-width: 1240px; margin: 0 auto; padding: 24px; }
  .flow { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 20px; font-size: 14px; }
  .node { background: #fff; border: 1px solid var(--line); border-radius: 8px; padding: 8px 12px; }
  .node b { color: var(--accent); }
  .arrow { color: var(--muted); }
  .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(340px, 1fr)); gap: 16px; }
  .card { background: #fff; border: 1px solid var(--line); border-top: 4px solid var(--accent); border-radius: 8px; padding: 16px; }
  .card h2 { margin: 0 0 4px; font-size: 18px; }
  .meta { color: var(--muted); font-size: 13px; margin-bottom: 10px; font-family: Consolas, monospace; }
  .check { border-left: 3px solid var(--line); padding: 6px 10px; margin: 8px 0; }
  .check.ok { border-color: var(--ok); }
  .check.err { border-color: var(--err); }
  .label { font-size: 12px; text-transform: uppercase; letter-spacing: .04em; color: var(--muted); }
  .ok .label .mark { color: var(--ok); }
  .err .label .mark { color: var(--err); }
  .value { margin-top: 2px; word-break: break-word; }
  .err .value { color: var(--err); font-size: 13px; }
  .via { font-size: 12px; color: var(--muted); margin: 10px 0 0; }
  code { font-family: Consolas, monospace; font-size: 12.5px; background: #eff1f3; padding: 1px 4px; border-radius: 4px; }
  table { width: 100%; border-collapse: collapse; font-size: 14px; margin-top: 4px; }
  th, td { text-align: left; padding: 4px 6px; border-bottom: 1px solid var(--line); }
  button { background: var(--accent); color: #fff; border: 0; border-radius: 6px; padding: 8px 16px; font-size: 14px; cursor: pointer; }
  footer { color: var(--muted); font-size: 13px; text-align: center; padding: 8px 24px 32px; }
</style>
</head>
<body>
<header>
  <h1>Mini Landing Zone — deployed with __FLAVOR__</h1>
  <p>3 resource groups · hub &amp; spoke · every VM reads Key Vault and Storage with its managed identity, over private endpoints</p>
</header>
<main>
  <div class="flow">
    <span class="node">Your browser</span><span class="arrow">→ HTTP :80 →</span>
    <span class="node"><b>Hub VM</b> · nginx · public IP</span><span class="arrow">→ VNet peering →</span>
    <span class="node"><b>App VM</b> · this page (/)</span><span class="arrow">+</span>
    <span class="node"><b>Data VM</b> · product API (/api)</span>
  </div>
  <div class="grid">
    <section class="card" id="hub"><h2>Hub · platform</h2><div class="meta">loading…</div><div class="body"></div></section>
    <section class="card" id="app"><h2>App spoke · web</h2><div class="meta">loading…</div><div class="body"></div></section>
    <section class="card" id="data"><h2>Data spoke · API</h2><div class="meta">loading…</div><div class="body"></div></section>
  </div>
  <p><button onclick="load()">Refresh</button> <span class="via">Last refresh: <span id="updated">–</span></span></p>
</main>
<footer>Each check is a live call made by the VM in that resource group. Red items usually turn green within a few minutes of a fresh deployment (role assignments and private DNS take a moment).</footer>
<script>
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

async function call(url) {
  const started = performance.now();
  try {
    const res = await fetch(url, { cache: 'no-store' });
    const via = res.headers.get('X-LZ-Hub');
    const text = await res.text();
    if (!res.ok) {
      const hint = res.status >= 502 ? ' – the hub could not reach this VM (still booting, or peering/NSG issue)' : '';
      return { error: `HTTP ${res.status} for ${url}${hint}`, via };
    }
    return { data: JSON.parse(text), via, ms: Math.round(performance.now() - started) };
  } catch (e) {
    return { error: e.message };
  }
}

function item(label, result, fmt = v => esc(v)) {
  if (!result) return '';
  if (result.ok) {
    return `<div class="check ok"><div class="label"><span class="mark">✔</span> ${label}</div><div class="value">${fmt(result.value)}</div></div>`;
  }
  return `<div class="check err"><div class="label"><span class="mark">✖</span> ${label}</div><div class="value">${esc(result.error)}</div></div>`;
}

function dnsItem(label, svc) {
  if (!svc) return '';
  const d = svc.dns || {};
  const result = d.ip && d.private
    ? { ok: true, value: `resolves to <b>${esc(d.ip)}</b> (private endpoint)` }
    : { ok: false, error: d.ip ? `resolves to public IP ${d.ip} – private DNS zone link missing?` : (d.error || 'not resolved') };
  return item(`${label} <code>${esc(svc.name)}</code>`, result, v => v);
}

function products(rows) {
  return `<table><tr><th>SKU</th><th>Product</th><th>Price</th><th>Stock</th></tr>` +
    rows.map(r => `<tr><td>${esc(r.sku)}</td><td>${esc(r.name)}</td><td>€${Number(r.price).toFixed(2)}</td><td>${esc(r.stock)}</td></tr>`).join('') +
    `</table>`;
}

function bootDiag(list) {
  if (!list.length) return 'no boot diagnostics containers yet';
  return `${list.length} container(s): ` + list.map(c => `<code>${esc(c)}</code>`).join(' ');
}

function render(id, res, body) {
  const card = document.getElementById(id);
  const meta = card.querySelector('.meta');
  const target = card.querySelector('.body');
  if (res.error) {
    meta.textContent = '';
    target.innerHTML = item('Request', { ok: false, error: res.error });
    return;
  }
  const d = res.data, vm = d.vm || {};
  meta.textContent = [vm.resource_group, vm.name, vm.private_ip, vm.size].filter(Boolean).join(' · ');
  target.innerHTML = body(d) + dnsItem('Key Vault', d.key_vault) + dnsItem('Storage', d.storage_account) +
    (res.via ? `<p class="via">Routed through hub nginx on <code>${esc(res.via)}</code> · ${res.ms} ms</p>` : '');
}

async function load() {
  const [hub, app, data] = await Promise.all([call('/hub/info'), call('/app/info'), call('/api/products')]);
  render('hub', hub, d =>
    item('Platform banner · secret in hub Key Vault', d.platform_banner) +
    item('Boot diagnostics · hub Storage collects every VM', d.boot_diagnostics, bootDiag));
  render('app', app, d =>
    item('Welcome message · secret in app Key Vault', d.welcome_message) +
    item('Announcement · blob in app Storage', d.announcement) +
    item('Page views · counter blob in app Storage', d.page_views));
  render('data', data, d =>
    item('Dataset · secret in data Key Vault', d.dataset) +
    item('Products · JSON blob in data Storage', d.products, products) +
    item('API calls · counter blob in data Storage', d.api_calls));
  document.getElementById('updated').textContent = new Date().toLocaleTimeString();
}

load();
</script>
</body>
</html>
"""


if __name__ == "__main__":
    print(f"Mini Landing Zone workload: role={ROLE} flavor={FLAVOR} listening on {LISTEN_ADDR}:{LISTEN_PORT}", flush=True)
    ThreadingHTTPServer((LISTEN_ADDR, LISTEN_PORT), Handler).serve_forever()
