// Музыка Yandex для Mac
// Плеер Яндекс Музыки в строке меню macOS.
// Разработано produmano.kg - реклама: Агентство Добрых Дел (dobroe.agency)
// Лицензия MIT. https://github.com/kolosovtem/yandex-music-mac

import AppKit
import SwiftUI
import WebKit
import MediaPlayer
import Combine
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Константы

let kAppName   = "Музыка Yandex для Mac"
let kMusicURL  = URL(string: "https://music.yandex.ru/")!
let kAdURL     = URL(string: "https://dobroe.agency/")!
let kThanksURL = URL(string: "https://t.me/dobroeagency")!
let kDevURL    = URL(string: "https://produmano.kg/")!
let kRepoURL   = URL(string: "https://github.com/kolosovtem/yandex-music-mac")!

enum PlayerCommand: String { case toggle, next, prev, like }

// MARK: - JS-мост к веб-плееру
// Порядок: window.externalAPI (если есть) -> кнопки плеера по aria-label / data-test-id -> клавиатура.
// Состояние: navigator.mediaSession + элементы audio/video + externalAPI.

let bridgeJS = #"""
(function(){
  if (window.__ymState && window.__ymCmd && window.__ymSeek) return;
  function norm(s){ return (s||'').replace(/\s+/g,' ').trim().toLowerCase(); }
  function bars(){
    var sel = ['[class*="PlayerBar"]','[class*="playerBar"]','[class*="player-controls"]',
               '[data-test-id*="PLAYERBAR"]','[data-test-id*="PLAYER_BAR"]','footer'];
    var out = [];
    sel.forEach(function(s){ try { document.querySelectorAll(s).forEach(function(e){ out.push(e); }); } catch(e){} });
    return out;
  }
  var RULES = {
    toggle: { label: /^(пауза|воспроизведение|воспроизвести|играть|слушать|продолжить|pause|play|resume)$/, test: /(^|_)(PLAY|PAUSE)(_|$)/ },
    pause:  { label: /^(пауза|pause)$/, test: /(^|_)PAUSE(_|$)/ },
    next:   { label: /(следующ|next)/, test: /(^|_)NEXT(_|$)/ },
    prev:   { label: /(предыдущ|previous|prev)/, test: /(^|_)(PREV|PREVIOUS)(_|$)/ },
    like:   { label: /(нравится|like)/, test: /(^|_)LIKE(_|$)/, not: /(не нравится|dislike)/ }
  };
  function match(el, r){
    var l = norm(el.getAttribute('aria-label') || el.getAttribute('title'));
    var t = (el.getAttribute('data-test-id') || '').toUpperCase();
    if (r.not && (r.not.test(l) || /DISLIKE/.test(t))) return false;
    return (l && r.label.test(l)) || (t && r.test.test(t));
  }
  function find(name, barOnly){
    var r = RULES[name]; var roots = bars(); if (!barOnly) roots.push(document);
    for (var i = 0; i < roots.length; i++) {
      var els = roots[i].querySelectorAll('button,[role="button"]');
      for (var j = 0; j < els.length; j++) { if (match(els[j], r)) return els[j]; }
    }
    return null;
  }
  function media(){
    var m = window.__ymMedia;
    if (m && m.duration > 0 && isFinite(m.duration)) return m;
    var els = document.querySelectorAll('audio,video');
    for (var i = 0; i < els.length; i++) { if (els[i].duration > 0 && isFinite(els[i].duration)) return els[i]; }
    return null;
  }
  function timeRange(){
    var best = null, roots = bars();
    for (var i = 0; i < roots.length; i++) {
      var rs = roots[i].querySelectorAll('input[type="range"]');
      for (var j = 0; j < rs.length; j++) {
        var mx = parseFloat(rs[j].max) || 0;
        if (mx > 1 && (!best || mx > (parseFloat(best.max) || 0))) best = rs[j];
      }
    }
    return best;
  }
  window.__ymSeek = function(t){
    try { var api = window.externalAPI; if (api && typeof api.setPosition === 'function') { api.setPosition(t); return 'api'; } } catch(e) {}
    var m = media(); if (m) { m.currentTime = t; return 'media'; }
    var r = timeRange();
    if (r) {
      var setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      setter.call(r, String(t));
      r.dispatchEvent(new Event('input', { bubbles: true }));
      r.dispatchEvent(new Event('change', { bubbles: true }));
      return 'range';
    }
    return 'none';
  };
  function key(k, code){
    var o = { key: k, code: code, bubbles: true, cancelable: true };
    var t = document.body || document.documentElement;
    t.dispatchEvent(new KeyboardEvent('keydown', o));
    t.dispatchEvent(new KeyboardEvent('keyup', o));
  }
  window.__ymCmd = function(c){
    try {
      var api = window.externalAPI;
      var m = { toggle: 'togglePause', next: 'next', prev: 'prev', like: 'toggleLike' }[c];
      if (api && m && typeof api[m] === 'function') { api[m](); return 'api'; }
    } catch(e) {}
    var b = find(c, c === 'toggle' || c === 'like');
    if (b) { b.click(); return 'button'; }
    if (c === 'toggle') { key(' ', 'Space'); return 'key'; }
    if (c === 'next') { key('l', 'KeyL'); return 'key'; }
    if (c === 'prev') { key('k', 'KeyK'); return 'key'; }
    if (c === 'like') { key('f', 'KeyF'); return 'key'; }
    return 'none';
  };
  window.__ymState = function(){
    var s = { title: '', artist: '', cover: '', playing: false, liked: false, likeKnown: false, position: 0, duration: 0 };
    var ms = navigator.mediaSession;
    try {
      if (ms && ms.metadata) {
        s.title = ms.metadata.title || '';
        s.artist = ms.metadata.artist || '';
        var a = ms.metadata.artwork || [];
        if (a.length) s.cover = a[a.length - 1].src || '';
      }
    } catch(e) {}
    var media = false;
    try { document.querySelectorAll('audio,video').forEach(function(m){ if (!m.paused) media = true; }); } catch(e) {}
    var ps = ms ? ms.playbackState : 'none';
    if (ps === 'playing') s.playing = true;
    else if (ps === 'paused') s.playing = false;
    else s.playing = media || !!find('pause', true);
    try {
      var api = window.externalAPI;
      if (api) {
        if (!s.title && api.getCurrentTrack) {
          var t = api.getCurrentTrack();
          if (t) {
            s.title = t.title || '';
            s.artist = (t.artists || []).map(function(x){ return x.title; }).join(', ');
            if (t.cover) s.cover = 'https://' + String(t.cover).replace('%%', '400x400');
            s.liked = !!t.liked; s.likeKnown = true;
          }
        }
        if (api.isPlaying) s.playing = !!api.isPlaying();
      }
    } catch(e) {}
    try {
      var ap = window.externalAPI;
      if (ap && ap.getProgress) { var pr = ap.getProgress(); if (pr && pr.duration > 0) { s.position = pr.position || 0; s.duration = pr.duration; } }
    } catch(e) {}
    if (!s.duration) { var md = media(); if (md) { s.position = md.currentTime; s.duration = md.duration; } }
    if (!s.duration) { var tr = timeRange(); if (tr) { s.duration = parseFloat(tr.max) || 0; s.position = parseFloat(tr.value) || 0; } }
    if (!s.likeKnown) {
      var lb = find('like', true);
      if (lb) {
        var p = lb.getAttribute('aria-pressed');
        if (p !== null) { s.liked = (p === 'true'); s.likeKnown = true; }
      }
    }
    return s;
  };
})();
"""#

// Запоминаем аудио-элемент плеера, даже если он не добавлен на страницу (для перемотки)
let mediaHookJS = #"""
(function(){
  var p = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function(){ try { window.__ymMedia = this; } catch(e) {} return p.apply(this, arguments); };
})();
"""#

// MARK: - Блокировка рекламы
// 1) правила WebKit не дают загружаться рекламным сетям; 2) CSS прячет рекламные блоки;
// 3) скрипт прячет карточки с пометкой «Реклама» и ссылками рекламной сети.

let adRulesJSON = #"""
[
 {"trigger":{"url-filter":"an\\.yandex\\.ru"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"yabs\\.yandex\\."},"action":{"type":"block"}},
 {"trigger":{"url-filter":"yandex\\.ru/ads/"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"yandex\\.ru/an/"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"adfox\\.ru"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"adfox\\.yandex"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"awaps\\.yandex\\."},"action":{"type":"block"}},
 {"trigger":{"url-filter":"googlesyndication\\.com"},"action":{"type":"block"}},
 {"trigger":{"url-filter":"doubleclick\\.net"},"action":{"type":"block"}}
]
"""#

let adBlockJS = #"""
(function(){
  if (window.__ymAdBlock) return; window.__ymAdBlock = true;
  var css = '[id^="yandex_rtb"],[id*="adfox" i],[class*="advert" i],[class*="AdBanner"],[class*="RtbBanner" i],' +
            '[class*="Rtb_" i],[class*="DirectBanner" i],[data-test-id*="ADVERT"],[data-test-id*="RTB"],' +
            '[data-test-id*="AD_BANNER"],[data-ym-ad="1"]{display:none!important}';
  function addStyle(){
    if (document.getElementById('ym-adblock-css')) return;
    var s = document.createElement('style'); s.id = 'ym-adblock-css'; s.textContent = css;
    (document.head || document.documentElement).appendChild(s);
  }
  function safe(el){
    return !el.closest('[class*="PlayerBar"],[class*="playerBar"],[role="row"],[class*="TrackRow"],[class*="Track_"],nav,header');
  }
  function hideCard(el){
    if (!el || !safe(el)) return;
    var card = el, n = el.parentElement;
    for (var i = 0; i < 10 && n && n !== document.body && n !== document.documentElement; i++) {
      if (n.getBoundingClientRect().width > 480) break;
      card = n; n = n.parentElement;
    }
    card.setAttribute('data-ym-ad', '1');
  }
  var LABEL = /^(реклама|ad|ads|advertisement|sponsored)$/i;
  function scan(){
    addStyle();
    document.querySelectorAll('a[href*="yabs.yandex"],a[href*="an.yandex"],a[href*="adfox"]').forEach(hideCard);
    var els = document.querySelectorAll('span,div,p,small,a,sup');
    for (var i = 0; i < els.length; i++) {
      var e = els[i];
      if (e.childElementCount === 0) {
        var t = (e.textContent || '').trim();
        if (t.length <= 14 && LABEL.test(t)) hideCard(e);
      }
    }
  }
  var pending = false;
  function schedule(){
    if (pending) return; pending = true;
    setTimeout(function(){ pending = false; try { scan(); } catch(e) {} }, 700);
  }
  new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
  schedule();
})();
"""#

// MARK: - Модель

final class PlayerModel: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var coverURL: URL?
    @Published var cover: NSImage?
    @Published var isPlaying = false
    @Published var liked = false
    @Published var likeKnown = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    var hasTrack: Bool { !title.isEmpty }
}

// MARK: - Глобальные горячие клавиши (Carbon)

final class HotKeys {
    static let shared = HotKeys()
    private var actions: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var handlerInstalled = false

    func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func fire(_ id: UInt32) { actions[id]?() }

    func register(id: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        installHandler()
        actions[id] = action
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x594D5553), id: id) // 'YMUS'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs.append(ref) }
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }
}

// MARK: - Строка перемотки

struct SeekBar: View {
    @ObservedObject var model: PlayerModel
    let seek: (Double) -> Void
    @State private var dragValue: Double? = nil

    var body: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { min(dragValue ?? model.position, max(model.duration, 1)) },
                                  set: { dragValue = $0 }),
                   in: 0...max(model.duration, 1),
                   onEditingChanged: { editing in
                       if !editing, let v = dragValue {
                           seek(v)
                           model.position = v
                           dragValue = nil
                       }
                   })
                .controlSize(.small)
            HStack {
                Text(fmt(dragValue ?? model.position))
                Spacer()
                Text(fmt(model.duration))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundColor(.secondary)
        }
    }

    func fmt(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Мини-плеер (поповер)

struct PopoverView: View {
    @ObservedObject var model: PlayerModel
    let action: (PlayerCommand) -> Void
    let openPlayer: () -> Void
    let seek: (Double) -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15))
                    if let img = model.cover {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "music.note").font(.system(size: 26)).foregroundColor(.secondary)
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 3) {
                    if model.hasTrack {
                        Text(model.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                        Text(model.artist).font(.system(size: 12)).foregroundColor(.secondary).lineLimit(1)
                    } else {
                        Text("Ничего не играет").font(.system(size: 13, weight: .semibold))
                        Text("Откройте плеер, войдите в Яндекс и включите музыку")
                            .font(.system(size: 11)).foregroundColor(.secondary).lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 26) {
                iconButton("backward.fill", size: 18) { action(.prev) }
                iconButton(model.isPlaying ? "pause.circle.fill" : "play.circle.fill", size: 38) { action(.toggle) }
                iconButton("forward.fill", size: 18) { action(.next) }
                iconButton(model.liked ? "heart.fill" : "heart", size: 17,
                           tint: model.liked ? .red : .primary) { action(.like) }
                iconButton("macwindow", size: 16, openPlayer)
                    .help("Открыть Яндекс Музыку")
            }
            .frame(maxWidth: .infinity)

            if model.duration > 0 {
                SeekBar(model: model, seek: seek)
            }

            Divider()

            VStack(spacing: 6) {
                Link(destination: kAdURL) {
                    Text("Реклама: Агентство Добрых Дел - маркетинг под ключ")
                        .font(.system(size: 11, weight: .medium))
                }
                HStack {
                    Link("Сказать спасибо", destination: kThanksURL).font(.system(size: 10))
                    Spacer()
                    Link("Разработано produmano.kg", destination: kDevURL).font(.system(size: 10))
                }
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    @ViewBuilder
    func iconButton(_ name: String, size: CGFloat, tint: Color = .primary, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: size)).foregroundColor(tint)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }
}

// MARK: - Приложение

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, NSPopoverDelegate {
    let model = PlayerModel()
    var statusItem: NSStatusItem!
    let popover = NSPopover()
    var window: NSWindow!
    var webView: WKWebView!
    var timer: Timer?
    var remoteOn = false
    var lastCommand: (PlayerCommand, Date)?
    var loadingCover: URL?

    let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["showTitle": true, "mediaKeys": true, "hotkeys": true, "hideAds": true, "titleLength": 32])
        setupMainMenu()
        setupWeb()
        setupStatusItem()
        setupPopover()
        if defaults.bool(forKey: "mediaKeys") { setupRemote() }
        if defaults.bool(forKey: "hotkeys") { setupHotkeys() }

        setPollInterval(1.5)

        if !defaults.bool(forKey: "launchedBefore") {
            defaults.set(true, forKey: "launchedBefore")
            showWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(); return true
    }

    // MARK: Веб-плеер

    func setupWeb() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.applicationNameForUserAgent = "Version/18.1 Safari/605.1.15"
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1180, height: 780), configuration: cfg)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        // Чтобы скрытое окно не «засыпало» и музыка с таймерами работали в фоне.
        let sel = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if let m = class_getInstanceMethod(WKWebView.self, sel) {
            typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(method_getImplementation(m), to: SetBool.self)(webView, sel, false)
        }

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = kAppName
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = webView
        window.minSize = NSSize(width: 800, height: 560)
        window.center()
        window.setFrameAutosaveName("YMMainWindow")

        applyAdBlock { [weak self] in self?.webView.load(URLRequest(url: kMusicURL)) }
    }

    func applyAdBlock(then done: (() -> Void)? = nil) {
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.removeAllContentRuleLists()
        ucc.addUserScript(WKUserScript(source: mediaHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        guard defaults.bool(forKey: "hideAds") else { done?(); return }
        ucc.addUserScript(WKUserScript(source: adBlockJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "ym-ads",
                                                                encodedContentRuleList: adRulesJSON) { list, error in
            DispatchQueue.main.async {
                if let list { ucc.add(list) }
                if let error { NSLog("YM adblock rules: \(error.localizedDescription)") }
                done?()
            }
        }
    }

    @objc func toggleHideAds() {
        defaults.set(!defaults.bool(forKey: "hideAds"), forKey: "hideAds")
        applyAdBlock { [weak self] in self?.webView.reload() }
    }

    // Ссылки target=_blank открываем в этом же окне
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            if isYandex(url) { webView.load(navigationAction.request) } else { NSWorkspace.shared.open(url) }
        }
        return nil
    }

    func isYandex(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        return ["yandex.ru", "yandex.kz", "yandex.by", "yandex.uz", "yandex.com", "ya.ru", "yandex.net"]
            .contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.poll() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hideWindow() {
        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideWindow()   // закрытие окна только прячет его, музыка продолжает играть
        return false
    }

    // MARK: Опрос состояния и команды

    func setPollInterval(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in self?.poll() }
    }

    func popoverDidClose(_ notification: Notification) { setPollInterval(1.5) }

    func seekTo(_ seconds: Double) {
        webView.evaluateJavaScript(bridgeJS + "\n;window.__ymSeek(\(seconds))") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.poll() }
        }
    }

    func poll() {
        webView.evaluateJavaScript(bridgeJS + "\n;window.__ymState()") { [weak self] result, _ in
            guard let self, let d = result as? [String: Any] else { return }
            self.apply(d)
        }
    }

    func apply(_ d: [String: Any]) {
        let title = (d["title"] as? String) ?? ""
        let artist = (d["artist"] as? String) ?? ""
        let playing = (d["playing"] as? Bool) ?? false
        let liked = (d["liked"] as? Bool) ?? false
        let likeKnown = (d["likeKnown"] as? Bool) ?? false
        let cover = URL(string: (d["cover"] as? String) ?? "")
        let position = (d["position"] as? Double) ?? 0
        let duration = (d["duration"] as? Double) ?? 0
        if abs(model.position - position) > 0.2 { model.position = position }
        if abs(model.duration - duration) > 0.5 { model.duration = duration; updateNowPlaying() }

        var changed = false
        if model.title != title { model.title = title; changed = true }
        if model.artist != artist { model.artist = artist; changed = true }
        if model.isPlaying != playing { model.isPlaying = playing; changed = true }
        if model.liked != liked { model.liked = liked }
        if model.likeKnown != likeKnown { model.likeKnown = likeKnown }
        if model.coverURL != cover {
            model.coverURL = cover
            model.cover = nil
            loadCover(cover)
            changed = true
        }
        if changed {
            updateStatusTitle()
            updateNowPlaying()
        }
    }

    func loadCover(_ url: URL?) {
        guard let url else { return }
        loadingCover = url
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let img = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.loadingCover == url else { return }
                self.model.cover = img
                self.updateNowPlaying()
            }
        }.resume()
    }

    func send(_ cmd: PlayerCommand) {
        // защита от двойного срабатывания (например, медиаклавиша + WebKit)
        if let lc = lastCommand, lc.0 == cmd, Date().timeIntervalSince(lc.1) < 0.35 { return }
        lastCommand = (cmd, Date())
        webView.evaluateJavaScript(bridgeJS + "\n;window.__ymCmd('\(cmd.rawValue)')") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.poll() }
        }
    }

    // MARK: Строка меню

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            let img = NSImage(systemSymbolName: "music.note", accessibilityDescription: kAppName)
            img?.isTemplate = true
            b.image = img
            b.imagePosition = .imageLeading
            b.target = self
            b.action = #selector(statusClicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusTitle()
    }

    func updateStatusTitle() {
        guard let b = statusItem?.button else { return }
        var text = ""
        if defaults.bool(forKey: "showTitle") && model.hasTrack {
            text = model.artist.isEmpty ? model.title : "\(model.artist) - \(model.title)"
            let maxLen = max(10, defaults.integer(forKey: "titleLength"))
            if text.count > maxLen { text = String(text.prefix(maxLen - 1)) + "…" }
            text = " " + text
        }
        b.title = text
        b.appearsDisabled = model.hasTrack && !model.isPlaying
        b.toolTip = model.hasTrack ? "\(model.artist) - \(model.title)" : kAppName
    }

    @objc func statusClicked(_ sender: NSStatusBarButton) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            statusItem.menu = buildMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopover()
        }
    }

    func setupPopover() {
        let view = PopoverView(model: model,
                               action: { [weak self] cmd in self?.send(cmd) },
                               openPlayer: { [weak self] in self?.popover.performClose(nil); self?.showWindow() },
                               seek: { [weak self] t in self?.seekTo(t) })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self
        popover.animates = true
    }

    func togglePopover() {
        guard let b = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            poll()
            setPollInterval(0.5)
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func buildMenu() -> NSMenu {
        let m = NSMenu()
        if model.hasTrack {
            let now = NSMenuItem(title: "\(model.artist) - \(model.title)", action: nil, keyEquivalent: "")
            now.isEnabled = false
            m.addItem(now)
            m.addItem(.separator())
        }
        m.addItem(item(model.isPlaying ? "Пауза" : "Играть", #selector(menuToggle)))
        m.addItem(item("Следующий трек", #selector(menuNext)))
        m.addItem(item("Предыдущий трек", #selector(menuPrev)))
        m.addItem(item(model.liked ? "Убрать из «Мне нравится»" : "Мне нравится", #selector(menuLike)))
        m.addItem(.separator())
        m.addItem(item("Открыть Яндекс Музыку", #selector(menuOpen)))
        m.addItem(item("Обновить страницу", #selector(menuReload)))
        m.addItem(.separator())

        let settings = NSMenu()
        settings.addItem(check("Скрывать рекламу на сайте", #selector(toggleHideAds), defaults.bool(forKey: "hideAds")))
        settings.addItem(check("Название трека в строке меню", #selector(toggleShowTitle), defaults.bool(forKey: "showTitle")))
        settings.addItem(check("Медиаклавиши (F7 F8 F9)", #selector(toggleMediaKeys), defaults.bool(forKey: "mediaKeys")))
        settings.addItem(check("Горячие клавиши ⌃⌥", #selector(toggleHotkeys), defaults.bool(forKey: "hotkeys")))
        settings.addItem(check("Запускать при входе в систему", #selector(toggleLogin), SMAppService.mainApp.status == .enabled))
        settings.addItem(.separator())
        settings.addItem(item("Выйти из аккаунта Яндекса…", #selector(resetLogin)))
        let sItem = NSMenuItem(title: "Настройки", action: nil, keyEquivalent: "")
        sItem.submenu = settings
        m.addItem(sItem)

        m.addItem(.separator())
        m.addItem(item("Реклама: Агентство Добрых Дел", #selector(openAd)))
        m.addItem(item("Сказать спасибо", #selector(openThanks)))
        m.addItem(item("Разработано produmano.kg", #selector(openDev)))
        m.addItem(item("Проект на GitHub", #selector(openRepo)))
        m.addItem(.separator())
        let q = NSMenuItem(title: "Выход", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.addItem(q)
        return m
    }

    func item(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        return i
    }

    func check(_ title: String, _ sel: Selector, _ on: Bool) -> NSMenuItem {
        let i = item(title, sel)
        i.state = on ? .on : .off
        return i
    }

    @objc func menuToggle() { send(.toggle) }
    @objc func menuNext() { send(.next) }
    @objc func menuPrev() { send(.prev) }
    @objc func menuLike() { send(.like) }
    @objc func menuOpen() { showWindow() }
    @objc func menuReload() { webView.reload() }
    @objc func openAd() { NSWorkspace.shared.open(kAdURL) }
    @objc func openThanks() { NSWorkspace.shared.open(kThanksURL) }
    @objc func openDev() { NSWorkspace.shared.open(kDevURL) }
    @objc func openRepo() { NSWorkspace.shared.open(kRepoURL) }

    @objc func toggleShowTitle() {
        defaults.set(!defaults.bool(forKey: "showTitle"), forKey: "showTitle")
        updateStatusTitle()
    }

    @objc func toggleMediaKeys() {
        let on = !defaults.bool(forKey: "mediaKeys")
        defaults.set(on, forKey: "mediaKeys")
        on ? setupRemote() : teardownRemote()
    }

    @objc func toggleHotkeys() {
        let on = !defaults.bool(forKey: "hotkeys")
        defaults.set(on, forKey: "hotkeys")
        on ? setupHotkeys() : HotKeys.shared.unregisterAll()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert("Не получилось изменить автозапуск",
                  "Переместите приложение в папку «Программы» и попробуйте ещё раз.\n\n\(error.localizedDescription)")
        }
    }

    @objc func resetLogin() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Выйти из аккаунта Яндекса?"
        a.informativeText = "Будут удалены cookies и данные сайта внутри приложения. Потом нужно будет войти заново."
        a.addButton(withTitle: "Выйти")
        a.addButton(withTitle: "Отмена")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            self?.webView.load(URLRequest(url: kMusicURL))
            self?.showWindow()
        }
    }

    func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Медиаклавиши и «Сейчас играет»

    func setupRemote() {
        guard !remoteOn else { return }
        remoteOn = true
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.isEnabled = true
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.send(.toggle); return .success }
        c.playCommand.isEnabled = true
        c.playCommand.addTarget { [weak self] _ in
            if self?.model.isPlaying == false { self?.send(.toggle) }
            return .success
        }
        c.pauseCommand.isEnabled = true
        c.pauseCommand.addTarget { [weak self] _ in
            if self?.model.isPlaying == true { self?.send(.toggle) }
            return .success
        }
        c.nextTrackCommand.isEnabled = true
        c.nextTrackCommand.addTarget { [weak self] _ in self?.send(.next); return .success }
        c.previousTrackCommand.isEnabled = true
        c.previousTrackCommand.addTarget { [weak self] _ in self?.send(.prev); return .success }
        updateNowPlaying()
    }

    func teardownRemote() {
        remoteOn = false
        let c = MPRemoteCommandCenter.shared()
        [c.togglePlayPauseCommand, c.playCommand, c.pauseCommand, c.nextTrackCommand, c.previousTrackCommand]
            .forEach { $0.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func updateNowPlaying() {
        guard remoteOn else { return }
        let center = MPNowPlayingInfoCenter.default()
        guard model.hasTrack else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: model.title,
            MPMediaItemPropertyArtist: model.artist,
            MPNowPlayingInfoPropertyPlaybackRate: model.isPlaying ? 1.0 : 0.0
        ]
        if model.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = model.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = model.position
        }
        if let img = model.cover {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        center.nowPlayingInfo = info
        center.playbackState = model.isPlaying ? .playing : .paused
    }

    // MARK: Горячие клавиши

    func setupHotkeys() {
        HotKeys.shared.unregisterAll()
        let mods = controlKey | optionKey
        HotKeys.shared.register(id: 1, keyCode: kVK_Space, modifiers: mods) { [weak self] in self?.send(.toggle) }
        HotKeys.shared.register(id: 2, keyCode: kVK_RightArrow, modifiers: mods) { [weak self] in self?.send(.next) }
        HotKeys.shared.register(id: 3, keyCode: kVK_LeftArrow, modifiers: mods) { [weak self] in self?.send(.prev) }
        HotKeys.shared.register(id: 4, keyCode: kVK_ANSI_L, modifiers: mods) { [weak self] in self?.send(.like) }
    }

    // MARK: Главное меню (нужно для ⌘C / ⌘V при входе в аккаунт)

    func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Скрыть окно", action: #selector(hideWindowAction), keyEquivalent: "w").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Выйти из \(kAppName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Отменить", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Повторить", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Вырезать", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let view = NSMenu(title: "Вид")
        view.addItem(withTitle: "Обновить", action: #selector(menuReload), keyEquivalent: "r").target = self
        view.addItem(withTitle: "Назад", action: #selector(goBack), keyEquivalent: "[").target = self
        view.addItem(withTitle: "Вперёд", action: #selector(goForward), keyEquivalent: "]").target = self
        viewItem.submenu = view
        main.addItem(viewItem)

        NSApp.mainMenu = main
    }

    @objc func hideWindowAction() { hideWindow() }
    @objc func goBack() { webView.goBack() }
    @objc func goForward() { webView.goForward() }
}

// MARK: - Точка входа

@main
struct YandexMusicMacApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
