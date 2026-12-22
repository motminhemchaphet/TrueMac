import Foundation

enum RemoteWebPage {
    static func html(macName: String) -> String {
        let safeMacName = macName
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")

        return #"""
<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="theme-color" content="#0b1020">
<title>True Mac Remote — \#(safeMacName)</title>
<link rel="icon" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><rect width='100' height='100' rx='22' fill='%23162447'/><text x='50' y='67' font-size='54' text-anchor='middle' fill='%2338bdf8'>⌘</text></svg>">
<style>
  :root {
    --bg: #080d1a;
    --card: rgba(255,255,255,0.06);
    --card-border: rgba(255,255,255,0.12);
    --accent: #38bdf8;
    --accent2: #818cf8;
    --green: #34d399;
    --red: #f87171;
    --orange: #fbbf24;
    --text: #f1f5f9;
    --muted: #94a3b8;
  }
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  html, body {
    margin: 0; padding: 0; width: 100%; height: 100%;
    background: radial-gradient(circle at top left, #152245, #080d1a 55%);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, sans-serif;
    overscroll-behavior: none;
  }
  .app {
    display: flex; flex-direction: column; height: 100dvh; max-width: 560px;
    margin: 0 auto; padding: env(safe-area-inset-top, 10px) 12px env(safe-area-inset-bottom, 10px);
    gap: 10px;
  }
  .topbar {
    display: flex; align-items: center; justify-content: space-between;
    padding: 8px 12px; border-radius: 14px;
    background: var(--card); border: 1px solid var(--card-border);
    backdrop-filter: blur(18px); -webkit-backdrop-filter: blur(18px);
  }
  .brand { display: flex; align-items: center; gap: 8px; font-weight: 700; font-size: 14px; }
  .dot { width: 9px; height: 9px; border-radius: 50%; background: var(--orange); box-shadow: 0 0 8px var(--orange); }
  .dot.ok { background: var(--green); box-shadow: 0 0 10px var(--green); }
  .dot.err { background: var(--red); box-shadow: 0 0 8px var(--red); }
  .status-txt { font-size: 11px; color: var(--muted); }
  .tabs {
    display: grid; grid-template-columns: repeat(4, 1fr); gap: 6px;
    padding: 4px; border-radius: 14px; background: var(--card); border: 1px solid var(--card-border);
  }
  .tab {
    border: none; background: transparent; color: var(--muted); padding: 9px 4px;
    border-radius: 10px; font-size: 12px; font-weight: 600; cursor: pointer;
    transition: all .15s ease;
  }
  .tab.active {
    background: linear-gradient(135deg, rgba(56,189,248,0.28), rgba(129,140,248,0.28));
    color: #fff; border: 1px solid rgba(56,189,248,0.45);
  }
  .panel { flex: 1; display: none; flex-direction: column; gap: 10px; min-height: 0; overflow-y: auto; }
  .panel.active { display: flex; }
  .card {
    background: var(--card); border: 1px solid var(--card-border); border-radius: 16px;
    padding: 12px; backdrop-filter: blur(18px);
  }
  .trackpad {
    flex: 1; min-height: 220px; border-radius: 18px;
    background: linear-gradient(160deg, rgba(56,189,248,0.08), rgba(129,140,248,0.06));
    border: 1px solid rgba(255,255,255,0.16);
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    user-select: none; -webkit-user-select: none; touch-action: none; position: relative;
  }
  .trackpad-hint { font-size: 12px; color: var(--muted); text-align: center; pointer-events: none; padding: 0 16px; line-height: 1.5; }
  .mouse-row { display: grid; grid-template-columns: 1fr 0.7fr 1fr; gap: 8px; }
  .btn {
    border: 1px solid rgba(255,255,255,0.14); background: rgba(255,255,255,0.08);
    color: var(--text); border-radius: 12px; padding: 11px 8px; font-size: 13px;
    font-weight: 600; cursor: pointer; text-align: center; user-select: none;
  }
  .btn:active { transform: scale(0.97); background: rgba(56,189,248,0.25); }
  .btn.primary { background: linear-gradient(135deg, #0284c7, #4f46e5); border-color: rgba(255,255,255,0.2); }
  .btn.toggle-on { background: rgba(52,211,153,0.24); border-color: var(--green); color: #ecfdf5; }
  .btn.danger { background: rgba(248,113,113,0.18); border-color: rgba(248,113,113,0.45); color: #fecaca; }
  .row { display: flex; gap: 8px; align-items: center; }
  .input {
    flex: 1; background: rgba(0,0,0,0.35); border: 1px solid rgba(255,255,255,0.18);
    border-radius: 11px; padding: 10px 12px; color: #fff; font-size: 14px; outline: none;
  }
  .input:focus { border-color: var(--accent); }
  .chips { display: flex; flex-wrap: wrap; gap: 6px; }
  .chip {
    border: 1px solid rgba(255,255,255,0.14); background: rgba(255,255,255,0.06);
    color: var(--text); border-radius: 9px; padding: 7px 10px; font-size: 12px; font-weight: 600; cursor: pointer;
  }
  .chip:active { background: rgba(56,189,248,0.25); }
  .media-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
  .media-btn {
    padding: 18px 8px; border-radius: 16px; border: 1px solid var(--card-border);
    background: rgba(255,255,255,0.07); color: #fff; font-size: 13px; font-weight: 600;
    display: flex; flex-direction: column; align-items: center; gap: 6px; cursor: pointer;
  }
  .media-btn .ico { font-size: 22px; }
  .media-btn:active { background: rgba(56,189,248,0.25); transform: scale(0.97); }
  .file-item {
    display: flex; align-items: center; justify-content: space-between; gap: 10px;
    padding: 10px; border-radius: 12px; background: rgba(0,0,0,0.25); border: 1px solid rgba(255,255,255,0.08);
    margin-top: 8px;
  }
  .file-meta { min-width: 0; flex: 1; }
  .file-name { font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .file-size { font-size: 11px; color: var(--muted); }
  .prog-wrap { height: 8px; border-radius: 99px; background: rgba(255,255,255,0.1); overflow: hidden; margin-top: 8px; }
  .prog-bar { height: 100%; width: 0%; background: linear-gradient(90deg, var(--accent), var(--green)); transition: width .12s linear; }
  .speed-grid { display: grid; grid-template-columns: repeat(2, 1fr); gap: 10px; }
  .stat-box {
    padding: 14px 12px; border-radius: 14px; background: rgba(0,0,0,0.28);
    border: 1px solid rgba(255,255,255,0.1); text-align: center;
  }
  .stat-val { font-size: 24px; font-weight: 800; color: var(--accent); font-variant-numeric: tabular-nums; }
  .stat-lbl { font-size: 11px; color: var(--muted); margin-top: 3px; }
  .auth-overlay {
    position: fixed; inset: 0; background: rgba(6,10,22,0.92); backdrop-filter: blur(20px);
    display: none; align-items: center; justify-content: center; padding: 20px; z-index: 50;
  }
  .auth-overlay.show { display: flex; }
  .auth-box { width: 100%; max-width: 380px; }
</style>
</head>
<body>
<div class="app">
  <div class="topbar">
    <div class="brand">
      <div id="dot" class="dot"></div>
      <div>
        <div>True Mac • <span id="macName">\#(safeMacName)</span></div>
        <div id="statusTxt" class="status-txt">Đang kết nối...</div>
      </div>
    </div>
    <button class="chip" onclick="renameDevice()">Đổi tên máy</button>
  </div>

  <div class="tabs">
    <button class="tab active" data-tab="remote">Chuột & Phím</button>
    <button class="tab" data-tab="media">Media</button>
    <button class="tab" data-tab="files">Gửi File</button>
    <button class="tab" data-tab="speed">Đo LAN</button>
  </div>

  <!-- TAB 1: TRACKPAD & KEYBOARD -->
  <div id="panel-remote" class="panel active">
    <div id="trackpad" class="trackpad">
      <div class="trackpad-hint">
        <b>Trackpad Cảm Ứng</b><br>
        1 ngón: Di chuột • Chạm: Click • Chạm đúp: Double Click<br>
        2 ngón chạm: Chuột phải • 2 ngón vuốt: Cuộn trang
      </div>
    </div>
    <div class="mouse-row">
      <button class="btn" onclick="clickBtn('left','click')">Chuột Trái</button>
      <button id="dragLockBtn" class="btn" onclick="toggleDragLock()">Kéo thả</button>
      <button class="btn" onclick="clickBtn('right','click')">Chuột Phải</button>
    </div>
    <div class="card">
      <div class="row" style="margin-bottom:8px;">
        <span style="font-size:12px;color:var(--muted);">Độ nhạy</span>
        <input id="sensSlider" type="range" min="0.6" max="3.2" step="0.1" value="1.5" style="flex:1;">
        <span id="sensVal" style="font-size:12px;font-weight:700;min-width:34px;text-align:right;">1.5x</span>
      </div>
      <div class="row" style="margin-bottom:8px;">
        <input id="textInput" class="input" type="text" placeholder="Nhập văn bản (hỗ trợ Tiếng Việt)..." autocomplete="off">
        <button class="btn primary" onclick="sendTypedText()">Gửi chữ</button>
      </div>
      <div class="chips" style="margin-bottom:8px;">
        <button class="chip" onclick="pressKey('backspace')">⌫ Xoá</button>
        <button class="chip" onclick="pressKey('space')">Space</button>
        <button class="chip" onclick="pressKey('enter')">↵ Enter</button>
        <button class="chip" onclick="pressKey('tab')">Tab</button>
        <button class="chip" onclick="pressKey('escape')">Esc</button>
        <button class="chip" onclick="pressKey('left')">◀</button>
        <button class="chip" onclick="pressKey('up')">▲</button>
        <button class="chip" onclick="pressKey('down')">▼</button>
        <button class="chip" onclick="pressKey('right')">▶</button>
      </div>
      <div class="chips">
        <button class="chip" onclick="pressKey('c',['cmd'])">⌘C Copy</button>
        <button class="chip" onclick="pressKey('v',['cmd'])">⌘V Paste</button>
        <button class="chip" onclick="pressKey('z',['cmd'])">⌘Z Undo</button>
        <button class="chip" onclick="pressKey('w',['cmd'])">⌘W Đóng</button>
        <button class="chip" onclick="pressKey('tab',['cmd'])">⌘Tab</button>
        <button class="chip" onclick="pressKey('mission_control')">Mission Ctrl</button>
        <button class="chip" onclick="pressKey('screenshot')">Chụp MH</button>
        <button class="chip" onclick="pressKey('lock_screen')">Khoá Mac</button>
      </div>
    </div>
  </div>

  <!-- TAB 2: MEDIA & PRESENTATION -->
  <div id="panel-media" class="panel">
    <div class="card">
      <div style="font-size:13px;font-weight:700;margin-bottom:10px;">Điều khiển Media & Âm lượng</div>
      <div class="media-grid">
        <button class="media-btn" onclick="pressMedia('prev')"><span class="ico">⏮</span>Bài trước</button>
        <button class="media-btn" style="background:rgba(56,189,248,0.22);border-color:rgba(56,189,248,0.5)" onclick="pressMedia('play')"><span class="ico">⏯</span>Play / Pause</button>
        <button class="media-btn" onclick="pressMedia('next')"><span class="ico">⏭</span>Bài tiếp</button>
        <button class="media-btn" onclick="pressMedia('voldown')"><span class="ico">🔉</span>Giảm âm</button>
        <button class="media-btn" onclick="pressMedia('mute')"><span class="ico">🔇</span>Tắt tiếng</button>
        <button class="media-btn" onclick="pressMedia('volup')"><span class="ico">🔊</span>Tăng âm</button>
        <button class="media-btn" onclick="pressMedia('brightdown')"><span class="ico">🔅</span>Giảm sáng</button>
        <button class="media-btn" onclick="pressKey('f',['fn'])" style="opacity:.85" disabled><span class="ico">🖥</span>Màn hình</button>
        <button class="media-btn" onclick="pressMedia('brightup')"><span class="ico">🔆</span>Tăng sáng</button>
      </div>
    </div>
    <div class="card">
      <div style="font-size:13px;font-weight:700;margin-bottom:10px;">Trình chiếu Slide (Keynote / PowerPoint / Web)</div>
      <div class="mouse-row" style="grid-template-columns:1fr 1fr 1fr;">
        <button class="btn" onclick="pressKey('left')">◀ Slide trước</button>
        <button class="btn primary" onclick="pressKey('enter',['cmd'])">Trình chiếu</button>
        <button class="btn" onclick="pressKey('right')">Slide sau ▶</button>
      </div>
    </div>
  </div>

  <!-- TAB 3: LAN FILE TRANSFER -->
  <div id="panel-files" class="panel">
    <div class="card">
      <div style="font-size:14px;font-weight:700;margin-bottom:4px;">Gửi File từ Điện thoại → Mac</div>
      <div style="font-size:11px;color:var(--muted);margin-bottom:10px;">Tốc độ tối đa theo mạng Wi-Fi / LAN, lưu thẳng vào thư mục TrueMac Share trên Mac.</div>
      <input id="filePicker" type="file" multiple style="display:none" onchange="uploadSelectedFiles(this.files)">
      <button class="btn primary" style="width:100%;" onclick="document.getElementById('filePicker').click()">Chọn Ảnh / Video / Tài liệu để gửi</button>
      <div id="uploadStatus" style="display:none;margin-top:10px;">
        <div class="row" style="justify-content:space-between;font-size:12px;">
          <span id="uploadLabel">Đang gửi...</span>
          <span id="uploadSpeed" style="color:var(--green);font-weight:700;">0 MB/s</span>
        </div>
        <div class="prog-wrap"><div id="uploadBar" class="prog-bar"></div></div>
      </div>
    </div>

    <div class="card">
      <div class="row" style="justify-content:space-between;">
        <div>
          <div style="font-size:14px;font-weight:700;">File từ Mac chia sẻ xuống</div>
          <div style="font-size:11px;color:var(--muted);">Chạm tải về thiết bị hoặc lưu vào Tệp</div>
        </div>
        <button class="chip" onclick="loadSharedFiles()">Làm mới</button>
      </div>
      <div id="sharedFilesList" style="margin-top:8px;font-size:12px;color:var(--muted);">Chưa có file nào được chia sẻ từ Mac.</div>
    </div>
  </div>

  <!-- TAB 4: LAN SPEED TEST -->
  <div id="panel-speed" class="panel">
    <div class="card">
      <div style="font-size:14px;font-weight:700;margin-bottom:4px;">Đo tốc độ mạng LAN (Điện thoại ↔ Mac)</div>
      <div style="font-size:11px;color:var(--muted);margin-bottom:12px;">Đo băng thông nội bộ thực tế giữa thiết bị này và Mac (không tốn data mạng ngoài).</div>
      <div class="speed-grid">
        <div class="stat-box"><div id="spDown" class="stat-val">--</div><div class="stat-lbl">Download (Mbps)</div></div>
        <div class="stat-box"><div id="spUp" class="stat-val">--</div><div class="stat-lbl">Upload (Mbps)</div></div>
        <div class="stat-box"><div id="spPing" class="stat-val">--</div><div class="stat-lbl">Ping TB (ms)</div></div>
        <div class="stat-box"><div id="spJitter" class="stat-val">--</div><div class="stat-lbl">Jitter (ms)</div></div>
      </div>
      <div id="speedNote" style="font-size:12px;color:var(--muted);margin-top:10px;text-align:center;">Nhấn nút bên dưới để bắt đầu kiểm tra</div>
      <div class="prog-wrap" style="margin-bottom:12px;"><div id="speedBar" class="prog-bar"></div></div>
      <button id="speedStartBtn" class="btn primary" style="width:100%;" onclick="runLanSpeedTest()">Bắt đầu đo tốc độ LAN</button>
    </div>
  </div>
</div>

<!-- AUTH MODAL -->
<div id="authModal" class="auth-overlay">
  <div class="card auth-box">
    <div style="font-size:17px;font-weight:800;margin-bottom:6px;">Kết nối True Mac</div>
    <div id="authMsg" style="font-size:12px;color:var(--muted);margin-bottom:12px;">
      Quét mã QR trong True Mac hoặc nhập mã PIN 6 số đang hiển thị trên Mac.
    </div>
    <input id="pinInput" class="input" type="tel" maxlength="6" placeholder="Nhập mã PIN 6 số" style="width:100%;text-align:center;font-size:20px;letter-spacing:4px;margin-bottom:10px;">
    <label style="display:flex;align-items:center;gap:8px;font-size:12px;color:var(--muted);margin-bottom:12px;">
      <input id="rememberCheck" type="checkbox" checked>
      Ghi nhớ thiết bị này (lần sau mở bookmark là điều khiển ngay)
    </label>
    <button class="btn primary" style="width:100%;" onclick="submitPinAuth()">Kết nối ngay</button>
  </div>
</div>

<script>
const LS_TOKEN = 'truemac_device_token';
const LS_NAME = 'truemac_device_name';
const LS_SENS = 'truemac_trackpad_sens';

let ws = null;
let authToken = localStorage.getItem(LS_TOKEN) || '';
let urlParams = new URLSearchParams(location.search);
let pairSecret = urlParams.get('pair') || '';
let dragLock = false;
let sens = parseFloat(localStorage.getItem(LS_SENS) || '1.5');

const sensSlider = document.getElementById('sensSlider');
const sensVal = document.getElementById('sensVal');
sensSlider.value = sens;
sensVal.textContent = sens.toFixed(1) + 'x';
sensSlider.oninput = () => {
  sens = parseFloat(sensSlider.value);
  sensVal.textContent = sens.toFixed(1) + 'x';
  localStorage.setItem(LS_SENS, sens);
};

// Tabs
document.querySelectorAll('.tab').forEach(btn => {
  btn.onclick = () => {
    document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
    document.querySelectorAll('.panel').forEach(p => p.classList.remove('active'));
    btn.classList.add('active');
    document.getElementById('panel-' + btn.dataset.tab).classList.add('active');
    if (btn.dataset.tab === 'files') loadSharedFiles();
  };
});

function guessDeviceName() {
  const saved = localStorage.getItem(LS_NAME);
  if (saved) return saved;
  const ua = navigator.userAgent;
  if (/iPhone/i.test(ua)) return 'iPhone';
  if (/iPad/i.test(ua)) return 'iPad';
  if (/Android/i.test(ua)) return 'Android';
  return 'Trình duyệt Mobile';
}

function setStatus(ok, text) {
  const dot = document.getElementById('dot');
  dot.className = 'dot ' + (ok === true ? 'ok' : ok === false ? 'err' : '');
  document.getElementById('statusTxt').textContent = text;
}

let reconnectTimer = null;
function connectWS(manualPin) {
  if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
  if (ws) {
    try { ws.onopen = null; ws.onmessage = null; ws.onclose = null; ws.onerror = null; ws.close(); } catch(_){}
  }
  const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
  const sock = new WebSocket(proto + '//' + location.host + '/ws');
  ws = sock;
  setStatus(null, 'Đang kết nối...');

  sock.onopen = () => {
    if (sock !== ws) return;
    sock.send(JSON.stringify({
      type: 'auth',
      pair: pairSecret,
      pin: manualPin || '',
      token: authToken,
      name: guessDeviceName(),
      remember: document.getElementById('rememberCheck').checked
    }));
  };

  sock.onmessage = (ev) => {
    if (sock !== ws) return;
    try {
      const msg = JSON.parse(ev.data);
      if (msg.type === 'auth_ok') {
        if (msg.token) {
          authToken = msg.token;
          if (msg.remembered === true) {
            localStorage.setItem(LS_TOKEN, authToken);
          } else {
            localStorage.removeItem(LS_TOKEN);
          }
        }
        if (pairSecret) {
          pairSecret = '';
          history.replaceState(null, '', '/');
        }
        document.getElementById('authModal').classList.remove('show');
        setStatus(true, (msg.remembered ? 'Đã ghi nhớ • ' : '') + (msg.deviceName || 'Đã kết nối'));
        loadSharedFiles();
      } else if (msg.type === 'auth_required') {
        if (authToken && !manualPin) {
          localStorage.removeItem(LS_TOKEN);
          authToken = '';
        }
        document.getElementById('authMsg').textContent = msg.reason || 'Nhập mã PIN 6 số trên True Mac hoặc quét lại mã QR.';
        document.getElementById('authModal').classList.add('show');
        setStatus(false, 'Chờ xác thực');
      } else if (msg.type === 'files_updated') {
        loadSharedFiles();
      }
    } catch(_){}
  };

  sock.onclose = () => {
    if (sock !== ws) return;
    if (document.getElementById('authModal').classList.contains('show')) return;
    setStatus(false, 'Mất kết nối — Đang thử lại...');
    reconnectTimer = setTimeout(() => {
      reconnectTimer = null;
      if (!document.getElementById('authModal').classList.contains('show')) {
        connectWS();
      }
    }, 1800);
  };
}

function submitPinAuth() {
  const pin = document.getElementById('pinInput').value.trim();
  if (!pin) return;
  connectWS(pin);
}

function renameDevice() {
  const next = prompt('Đặt tên cho thiết bị này:', guessDeviceName());
  if (!next) return;
  localStorage.setItem(LS_NAME, next.trim());
  if (ws && ws.readyState === 1) {
    ws.send(JSON.stringify({ type: 'rename', name: next.trim() }));
    setStatus(true, 'Đã ghi nhớ • ' + next.trim());
  }
}

function sendWS(obj) {
  if (ws && ws.readyState === 1) ws.send(JSON.stringify(obj));
}

// Trackpad Multi-touch with animationFrame delta batching
const tp = document.getElementById('trackpad');
let pendingDX = 0, pendingDY = 0, pendingSX = 0, pendingSY = 0, rafScheduled = false;
function flushMove() {
  rafScheduled = false;
  if (Math.abs(pendingDX) > 0.01 || Math.abs(pendingDY) > 0.01) {
    sendWS({ type: 'move', dx: pendingDX, dy: pendingDY });
    pendingDX = 0; pendingDY = 0;
  }
  if (Math.abs(pendingSX) >= 1 || Math.abs(pendingSY) >= 1) {
    sendWS({ type: 'scroll', dx: Math.round(pendingSX), dy: Math.round(pendingSY) });
    pendingSX = 0; pendingSY = 0;
  }
}
function scheduleFlush() {
  if (!rafScheduled) { rafScheduled = true; requestAnimationFrame(flushMove); }
}

let tStartTime = 0, tMovedDist = 0, maxFingers = 0;
let lastPts = new Map(), lastTapUp = 0;

tp.addEventListener('touchstart', (e) => {
  e.preventDefault();
  if (e.touches.length === 1 && lastPts.size === 0) {
    tStartTime = performance.now();
    tMovedDist = 0;
    maxFingers = 1;
  } else {
    maxFingers = Math.max(maxFingers, e.touches.length);
  }
  for (const t of e.changedTouches) {
    lastPts.set(t.identifier, { x: t.clientX, y: t.clientY });
  }
}, { passive: false });

tp.addEventListener('touchmove', (e) => {
  e.preventDefault();
  const touches = e.touches;
  if (touches.length === 1 && maxFingers === 1) {
    const t = touches[0];
    const prev = lastPts.get(t.identifier);
    if (prev) {
      const dx = t.clientX - prev.x;
      const dy = t.clientY - prev.y;
      tMovedDist += Math.hypot(dx, dy);
      const accel = 1 + Math.min(1.4, Math.hypot(dx, dy) / 28);
      pendingDX += dx * sens * accel;
      pendingDY += dy * sens * accel;
      scheduleFlush();
    }
    lastPts.set(t.identifier, { x: t.clientX, y: t.clientY });
  } else if (touches.length >= 2) {
    let sx = 0, sy = 0, count = 0;
    for (let i = 0; i < 2; i++) {
      const t = touches[i];
      const prev = lastPts.get(t.identifier);
      if (prev) {
        sx += t.clientX - prev.x;
        sy += t.clientY - prev.y;
        tMovedDist += Math.hypot(t.clientX - prev.x, t.clientY - prev.y);
        count++;
      }
      lastPts.set(t.identifier, { x: t.clientX, y: t.clientY });
    }
    if (count > 0) {
      pendingSX += (sx / count) * 1.8;
      pendingSY += (sy / count) * 1.8;
      scheduleFlush();
    }
  }
}, { passive: false });

tp.addEventListener('touchend', (e) => {
  e.preventDefault();
  for (const t of e.changedTouches) lastPts.delete(t.identifier);
  if (e.touches.length === 0) {
    const dt = performance.now() - tStartTime;
    if (tMovedDist < 10 && dt < 260) {
      if (maxFingers >= 2) {
        clickBtn('right', 'click');
      } else {
        const now = performance.now();
        if (now - lastTapUp < 270) {
          clickBtn('left', 'double');
          lastTapUp = 0;
        } else {
          clickBtn('left', 'click');
          lastTapUp = now;
        }
      }
    }
    maxFingers = 0;
  }
}, { passive: false });

tp.addEventListener('touchcancel', (e) => {
  for (const t of e.changedTouches) lastPts.delete(t.identifier);
  if (e.touches.length === 0) {
    lastPts.clear();
    maxFingers = 0;
    tMovedDist = 999;
  }
}, { passive: false });

function clickBtn(button, action) { sendWS({ type: 'click', button, action }); }
function toggleDragLock() {
  dragLock = !dragLock;
  const btn = document.getElementById('dragLockBtn');
  btn.classList.toggle('toggle-on', dragLock);
  btn.textContent = dragLock ? 'Đang giữ (Thả)' : 'Kéo thả';
  sendWS({ type: 'click', button: 'left', action: dragLock ? 'down' : 'up' });
}
function pressKey(key, modifiers = []) { sendWS({ type: 'key', key, modifiers }); }
function pressMedia(action) { sendWS({ type: 'media', action }); }
function sendTypedText() {
  const inp = document.getElementById('textInput');
  const txt = inp.value;
  if (!txt) return;
  sendWS({ type: 'text', text: txt });
  inp.value = '';
}
document.getElementById('textInput').addEventListener('keydown', (e) => {
  if (e.key === 'Enter') { e.preventDefault(); sendTypedText(); }
});

// LAN File Transfer
function formatBytes(b) {
  if (b < 1024) return b + ' B';
  if (b < 1048576) return (b/1024).toFixed(1) + ' KB';
  if (b < 1073741824) return (b/1048576).toFixed(2) + ' MB';
  return (b/1073741824).toFixed(2) + ' GB';
}

async function uploadSelectedFiles(fileList) {
  const files = Array.from(fileList || []);
  if (!files.length) return;
  const box = document.getElementById('uploadStatus');
  const lbl = document.getElementById('uploadLabel');
  const spd = document.getElementById('uploadSpeed');
  const bar = document.getElementById('uploadBar');
  box.style.display = 'block';

  let okCount = 0, failCount = 0;
  for (let i = 0; i < files.length; i++) {
    const f = files[i];
    const ok = await new Promise((resolve) => {
      const xhr = new XMLHttpRequest();
      const t0 = performance.now();
      xhr.open('POST', '/api/upload?name=' + encodeURIComponent(f.name) + '&token=' + encodeURIComponent(authToken));
      xhr.upload.onprogress = (ev) => {
        if (ev.lengthComputable) {
          const pct = Math.round((ev.loaded / ev.total) * 100);
          const sec = Math.max(0.05, (performance.now() - t0) / 1000);
          const mbps = (ev.loaded / 1048576) / sec;
          bar.style.width = pct + '%';
          lbl.textContent = `(${i+1}/${files.length}) ${f.name} — ${pct}%`;
          spd.textContent = mbps.toFixed(1) + ' MB/s';
        }
      };
      xhr.onload = () => resolve(xhr.status >= 200 && xhr.status < 300);
      xhr.onerror = () => resolve(false);
      xhr.send(f);
    });
    if (ok) okCount++; else failCount++;
  }
  lbl.textContent = failCount === 0
    ? `Đã gửi xong ${okCount} file lên Mac!`
    : `Đã gửi ${okCount}/${files.length} file (${failCount} file lỗi).`;
  bar.style.width = failCount === 0 ? '100%' : '0%';
  document.getElementById('filePicker').value = '';
}

async function loadSharedFiles() {
  if (!authToken) return;
  try {
    const res = await fetch('/api/files?token=' + encodeURIComponent(authToken));
    if (!res.ok) return;
    const list = await res.json();
    const el = document.getElementById('sharedFilesList');
    if (!list.length) {
      el.innerHTML = 'Chưa có file nào được chia sẻ từ Mac.';
      return;
    }
    el.innerHTML = list.map(f => `
      <div class="file-item">
        <div class="file-meta">
          <div class="file-name">${escapeHtml(f.name)}</div>
          <div class="file-size">${formatBytes(f.sizeBytes)}</div>
        </div>
        <a class="btn primary" style="text-decoration:none;padding:8px 12px;font-size:12px;" href="/api/files/${encodeURIComponent(f.id)}?token=${encodeURIComponent(authToken)}" download="${escapeHtml(f.name)}">Tải về</a>
      </div>
    `).join('');
  } catch(_){}
}
function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
}

// LAN Speed Test
let speedRunning = false;
async function runLanSpeedTest() {
  if (speedRunning || !authToken) return;
  speedRunning = true;
  const btn = document.getElementById('speedStartBtn');
  const note = document.getElementById('speedNote');
  const bar = document.getElementById('speedBar');
  btn.disabled = true; btn.textContent = 'Đang đo...';
  bar.style.width = '0%';

  try {
    // 1. Ping & Jitter
    note.textContent = 'Bước 1/3: Đang đo Ping & Jitter nội bộ...';
    const rtts = [];
    for (let i = 0; i < 15; i++) {
      const t0 = performance.now();
      const pingRes = await fetch('/api/ping?token=' + encodeURIComponent(authToken) + '&n=' + i, { cache: 'no-store' });
      if (!pingRes.ok) throw new Error('HTTP ' + pingRes.status);
      rtts.push(performance.now() - t0);
      bar.style.width = Math.round(((i + 1) / 15) * 20) + '%';
    }
    const pingAvg = rtts.reduce((a, b) => a + b, 0) / rtts.length;
    let jitSum = 0;
    for (let i = 1; i < rtts.length; i++) jitSum += Math.abs(rtts[i] - rtts[i - 1]);
    const jitter = rtts.length > 1 ? jitSum / (rtts.length - 1) : 0;
    document.getElementById('spPing').textContent = pingAvg.toFixed(1);
    document.getElementById('spJitter').textContent = jitter.toFixed(1);

    // 2. Download (Mac -> Phone, 32 MB stream)
    note.textContent = 'Bước 2/3: Đang đo Download (Mac → Điện thoại)...';
    const dlTotal = 32 * 1024 * 1024;
    const dlT0 = performance.now();
    const dlRes = await fetch('/api/speedtest/download?bytes=' + dlTotal + '&token=' + encodeURIComponent(authToken), { cache: 'no-store' });
    if (!dlRes.ok || !dlRes.body) throw new Error('Download HTTP ' + dlRes.status);
    const reader = dlRes.body.getReader();
    let dlRead = 0;
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      dlRead += value.byteLength;
      const sec = Math.max(0.02, (performance.now() - dlT0) / 1000);
      const mbps = (dlRead * 8) / 1e6 / sec;
      document.getElementById('spDown').textContent = mbps.toFixed(1);
      bar.style.width = Math.round(20 + (dlRead / dlTotal) * 40) + '%';
    }
    const dlSec = Math.max(0.02, (performance.now() - dlT0) / 1000);
    const dlMbps = (dlRead * 8) / 1e6 / dlSec;
    document.getElementById('spDown').textContent = dlMbps.toFixed(1);

    // 3. Upload (Phone -> Mac, 24 MB)
    note.textContent = 'Bước 3/3: Đang đo Upload (Điện thoại → Mac)...';
    const ulChunkSize = 16 * 1024 * 1024;
    const ulBuf = new Uint8Array(ulChunkSize);
    const ulT0 = performance.now();
    await new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest();
      xhr.open('POST', '/api/speedtest/upload?token=' + encodeURIComponent(authToken));
      xhr.upload.onprogress = (ev) => {
        if (ev.lengthComputable) {
          const sec = Math.max(0.02, (performance.now() - ulT0) / 1000);
          const mbps = (ev.loaded * 8) / 1e6 / sec;
          document.getElementById('spUp').textContent = mbps.toFixed(1);
          bar.style.width = Math.round(60 + (ev.loaded / ulChunkSize) * 40) + '%';
        }
      };
      xhr.onload = () => (xhr.status >= 200 && xhr.status < 300) ? resolve() : reject(new Error('Upload HTTP ' + xhr.status));
      xhr.onerror = () => reject(new Error('Upload error'));
      xhr.send(ulBuf);
    });
    const ulSec = Math.max(0.02, (performance.now() - ulT0) / 1000);
    const ulMbps = (ulChunkSize * 8) / 1e6 / ulSec;
    document.getElementById('spUp').textContent = ulMbps.toFixed(1);
    bar.style.width = '100%';
    note.textContent = `Hoàn tất! Tải xuống ${(dlMbps/8).toFixed(1)} MB/s • Tải lên ${(ulMbps/8).toFixed(1)} MB/s`;

    sendWS({
      type: 'speedtest_report',
      pingAvgMs: pingAvg,
      jitterMs: jitter,
      downloadMbps: dlMbps,
      uploadMbps: ulMbps
    });
  } catch (err) {
    note.textContent = 'Lỗi khi đo tốc độ: ' + err.message;
  } finally {
    speedRunning = false;
    btn.disabled = false; btn.textContent = 'Đo lại tốc độ LAN';
  }
}

connectWS();
</script>
</body>
</html>
"""#
    }
}
