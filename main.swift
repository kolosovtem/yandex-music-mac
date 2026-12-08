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

enum PlayerCommand: String { case toggle, pause, next, prev, like }

// MARK: - JS-мост к веб-плееру
// Порядок: window.externalAPI (если есть) -> кнопки плеера по aria-label / data-test-id -> клавиатура.
// Состояние: navigator.mediaSession + элементы audio/video + externalAPI.

let bridgeJS = #"""
(function(){
  if (window.__ymV === 5) return; window.__ymV = 5;
  function root(){
    return document.querySelector('[data-test-id="PLAYERBAR_DESKTOP"]') ||
           document.querySelector('[data-test-id*="PLAYERBAR"]') ||
           document.querySelector('[class*="PlayerBar"]') || null;
  }
  function q(id){ var r = root(); return r ? r.querySelector('[data-test-id="' + id + '"]') : null; }
  function qa(id){ var r = root(); return r ? Array.prototype.slice.call(r.querySelectorAll('[data-test-id="' + id + '"]')) : []; }
  function norm(s){ return (s || '').replace(/\s+/g, ' ').trim(); }
  function byLabel(rx){
    var r = root(); if (!r) return null;
    var els = r.querySelectorAll('button[aria-label]');
    for (var i = 0; i < els.length; i++) { if (rx.test(norm(els[i].getAttribute('aria-label')).toLowerCase())) return els[i]; }
    return null;
  }
  function likeBtn(){
    var b = q('LIKE_BUTTON'); if (b) return b;
    var r = root(); if (!r) return null;
    var els = r.querySelectorAll('button[aria-label],[role="button"][aria-label]');
    for (var i = 0; i < els.length; i++) {
      var l = norm(els[i].getAttribute('aria-label')).toLowerCase();
      if (/(don.?t|dislike|не нрав|не рекоменд|не интерес)/.test(l)) continue;
      if (/(^|\s)like($|\s)|нравится/.test(l)) return els[i];
    }
    return null;
  }
  function toggleBtn(){
    return q('PAUSE_BUTTON') || q('PLAY_BUTTON') ||
           byLabel(/^(пауза|воспроизведение|играть|слушать|продолжить|pause|play|playback|resume)$/);
  }
  function isPlaying(){
    if (q('PAUSE_BUTTON')) return true;
    if (q('PLAY_BUTTON')) {
      var l = norm(q('PLAY_BUTTON').getAttribute('aria-label')).toLowerCase();
      if (/^(пауза|pause)$/.test(l)) return true;
      if (l) return false;
    }
    if (byLabel(/^(пауза|pause)$/)) return true;
    var ms = navigator.mediaSession;
    if (ms && ms.playbackState === 'playing') return true;
    var m = media(); return !!(m && !m.paused);
  }
  function media(){
    var m = window.__ymMedia;
    if (m && m.duration > 0 && isFinite(m.duration)) return m;
    var els = document.querySelectorAll('audio,video');
    for (var i = 0; i < els.length; i++) { if (els[i].duration > 0 && isFinite(els[i].duration)) return els[i]; }
    return null;
  }
  function slider(){
    var s = q('TIMECODE_SLIDER');
    if (s && s.tagName !== 'INPUT') s = s.querySelector('input[type="range"]');
    if (s) return s;
    var r = root(); if (!r) return null;
    var best = null, rs = r.querySelectorAll('input[type="range"]');
    for (var i = 0; i < rs.length; i++) {
      var mx = parseFloat(rs[i].max) || 0;
      if (mx > 1 && (!best || mx > (parseFloat(best.max) || 0))) best = rs[i];
    }
    return best;
  }
  function parseTime(t){
    var p = norm(t).split(':').map(Number); var v = 0;
    for (var i = 0; i < p.length; i++) { if (isNaN(p[i])) return 0; v = v * 60 + p[i]; }
    return v;
  }
  function key(k, code){
    var o = { key: k, code: code, bubbles: true, cancelable: true };
    var t = document.body || document.documentElement;
    t.dispatchEvent(new KeyboardEvent('keydown', o));
    t.dispatchEvent(new KeyboardEvent('keyup', o));
  }
  window.__ymCmd = function(c){
    var b = null;
    if (c === 'pause') { if (!isPlaying()) return 'already'; b = toggleBtn(); }
    else if (c === 'toggle') b = toggleBtn();
    else if (c === 'next') b = q('NEXT_TRACK_BUTTON') || byLabel(/(следующ|next)/);
    else if (c === 'prev') b = q('PREVIOUS_TRACK_BUTTON') || byLabel(/(предыдущ|previous|prev)/);
    else if (c === 'like') b = likeBtn();
    if (b) { b.click(); return 'button'; }
    if (c === 'toggle') { key(' ', 'Space'); return 'key'; }
    return 'none';
  };
  window.__ymSeek = function(t){
    var s = slider();
    if (s) {
      var setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
      setter.call(s, String(Math.round(t)));
      s.dispatchEvent(new Event('input', { bubbles: true }));
      s.dispatchEvent(new Event('change', { bubbles: true }));
      return 'slider';
    }
    var m = media(); if (m) { m.currentTime = t; return 'media'; }
    return 'none';
  };
  window.__ymState = function(){
    var s = { title: '', artist: '', cover: '', playing: false, liked: false, likeKnown: false, position: 0, duration: 0, bar: !!root() };
    var rt = root();
    var t = q('TRACK_TITLE') || (rt ? rt.querySelector('a[href*="/track/"]') : null);
    if (t) s.title = norm(t.innerText);
    var ae = qa('SEPARATED_ARTIST_TITLE');
    if (!ae.length && rt) ae = Array.prototype.slice.call(rt.querySelectorAll('a[href*="/artist/"]'));
    var a = ae.map(function(e){ return norm(e.innerText); }).filter(Boolean);
    if (a.length) s.artist = a.filter(function(x, i){ return a.indexOf(x) === i; }).join(', ');
    var img = q('ENTITY_COVER_IMAGE');
    if (img && img.tagName !== 'IMG') img = img.querySelector('img');
    if (!img && rt) img = rt.querySelector('img');
    if (img) s.cover = (img.currentSrc || img.src || '').replace(/\/\d+x\d*$/, '/400x400');
    var ms = navigator.mediaSession;
    try {
      if (!s.title && ms && ms.metadata) {
        s.title = ms.metadata.title || ''; s.artist = s.artist || ms.metadata.artist || '';
        var aw = ms.metadata.artwork || []; if (!s.cover && aw.length) s.cover = aw[aw.length - 1].src || '';
      }
    } catch(e) {}
    s.playing = isPlaying();
    var sl = slider();
    if (sl) { s.duration = parseFloat(sl.max) || 0; s.position = parseFloat(sl.value) || 0; }
    if (!s.duration) {
      var st = q('TIMECODE_TIME_START'), en = q('TIMECODE_TIME_END');
      if (st && en) { s.position = parseTime(st.innerText); s.duration = parseTime(en.innerText); }
    }
    if (!s.duration) { var md = media(); if (md) { s.position = md.currentTime; s.duration = md.duration; } }
    var lb = likeBtn();
    if (lb) { var p = lb.getAttribute('aria-pressed'); if (p !== null) { s.liked = (p === 'true'); s.likeKnown = true; } }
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

// MARK: - Шторка в вырезе экрана (как Dynamic Island)

final class NotchState: ObservableObject {
    @Published var expanded = false
    var notchSize = CGSize(width: 190, height: 32)
    var expandedSize = CGSize(width: 420, height: 160)
}

struct NotchShape: Shape {
    var bottomRadius: CGFloat
    var topRadius: CGFloat = 8
    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let t = topRadius
        let b = min(bottomRadius, r.height / 2, (r.width - 2 * t) / 2)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchProgress: View {
    let position: Double
    let duration: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let f = duration > 0 ? min(max(position / duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22)).frame(height: 4)
                Capsule().fill(Color.white).frame(width: g.size.width * CGFloat(f), height: 4)
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                guard duration > 0, g.size.width > 0 else { return }
                let k = min(max(v.location.x / g.size.width, 0), 1)
                seek(Double(k) * duration)
            })
        }
        .frame(height: 12)
    }
}

struct NotchView: View {
    @ObservedObject var model: PlayerModel
    @ObservedObject var state: NotchState
    let action: (PlayerCommand) -> Void
    let seek: (Double) -> Void
    let hover: (Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                NotchShape(bottomRadius: state.expanded ? 24 : 10)
                    .fill(Color.black)
                if state.expanded {
                    content
                        .padding(.top, state.notchSize.height + 8)
                        .padding(.horizontal, 26)
                        .padding(.bottom, 14)
                        .transition(.opacity)
                }
            }
            .frame(width: state.expanded ? state.expandedSize.width : state.notchSize.width,
                   height: state.expanded ? state.expandedSize.height : state.notchSize.height)
            .onHover { hover($0) }
            Spacer(minLength: 0)
        }
        .frame(width: state.expandedSize.width, height: state.expandedSize.height, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: state.expanded)
    }

    var content: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.12))
                    if let img = model.cover {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "music.note").font(.system(size: 18)).foregroundColor(Color.white.opacity(0.6))
                    }
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(model.hasTrack ? model.title : "Ничего не играет")
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                    Text(model.hasTrack ? model.artist : "Включите музыку в окне плеера")
                        .font(.system(size: 11)).foregroundColor(Color.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { action(.like) } label: {
                    Image(systemName: model.liked ? "heart.fill" : "heart")
                        .font(.system(size: 15))
                        .foregroundColor(model.liked ? Color.red : Color.white.opacity(0.85))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                Text(fmt(model.position))
                NotchProgress(position: model.position, duration: model.duration, seek: seek)
                Text("-" + fmt(max(model.duration - model.position, 0)))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundColor(Color.white.opacity(0.6))

            HStack(spacing: 36) {
                notchButton("backward.fill", 16) { action(.prev) }
                notchButton(model.isPlaying ? "pause.fill" : "play.fill", 22) { action(.toggle) }
                notchButton("forward.fill", 16) { action(.next) }
            }
        }
    }

    func notchButton(_ name: String, _ size: CGFloat, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: size)).foregroundColor(.white)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func fmt(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class HoverTracker: NSResponder {
    var onChange: ((Bool) -> Void)?
    override func mouseEntered(with event: NSEvent) { onChange?(true) }
    override func mouseExited(with event: NSEvent) { onChange?(false) }
}

final class NotchController {
    let state = NotchState()
    weak var app: AppDelegate?
    var panel: NotchPanel?
    var hoverIcon = false
    var hoverNotch = false
    var hoverPanel = false
    var closeWork: DispatchWorkItem?
    var monitors: [Any] = []
    var notchRect = NSRect.zero

    init(app: AppDelegate) {
        self.app = app
        layout()
    }

    func screen() -> NSScreen? {
        if let s = NSScreen.screens.first(where: { s in
            if #available(macOS 12.0, *) { return s.auxiliaryTopLeftArea != nil }
            return false
        }) { return s }
        return NSScreen.main ?? NSScreen.screens.first
    }

    func layout() {
        guard let scr = screen() else { return }
        var nw: CGFloat = 190
        var nh: CGFloat = NSStatusBar.system.thickness
        if #available(macOS 12.0, *), let l = scr.auxiliaryTopLeftArea, let r = scr.auxiliaryTopRightArea {
            nw = max(r.minX - l.maxX, 120)
            nh = max(scr.safeAreaInsets.top, nh)
        }
        state.notchSize = CGSize(width: nw + 16, height: nh)
        state.expandedSize = CGSize(width: max(nw + 200, 420), height: nh + 132)
        let f = scr.frame
        panel?.setFrame(NSRect(x: f.midX - state.expandedSize.width / 2,
                               y: f.maxY - state.expandedSize.height,
                               width: state.expandedSize.width,
                               height: state.expandedSize.height), display: true)
        notchRect = NSRect(x: f.midX - nw / 2, y: f.maxY - nh, width: nw, height: nh)
    }

    func makePanel() {
        guard let app else { return }
        let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 8)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovable = false
        p.hidesOnDeactivate = false
        let view = NotchView(model: app.model, state: state,
                             action: { [weak app] c in app?.send(c) },
                             seek: { [weak app] t in app?.seekTo(t) },
                             hover: { [weak self] inside in self?.panelHover(inside) })
        p.contentView = FirstMouseHostingView(rootView: view)
        panel = p
        layout()
    }

    func startMonitors() {
        stopMonitors()
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.checkNotchHover() }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: handler) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { e in handler(e); return e }) { monitors.append(l) }
    }

    func stopMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    func checkNotchHover() {
        let inside = notchRect.insetBy(dx: -4, dy: -2).contains(NSEvent.mouseLocation)
        guard inside != hoverNotch else { return }
        hoverNotch = inside
        inside ? open() : scheduleClose(delay: 0.5)
    }

    func iconHover(_ inside: Bool) {
        hoverIcon = inside
        inside ? open() : scheduleClose(delay: 1.0)
    }

    func panelHover(_ inside: Bool) {
        hoverPanel = inside
        inside ? cancelClose() : scheduleClose(delay: 0.35)
    }

    func open() {
        guard let app, app.defaults.bool(forKey: "notch") else { return }
        if app.popover.isShown { return }
        cancelClose()
        if panel == nil { makePanel() }
        layout()
        guard let p = panel, !state.expanded else { return }
        p.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            self?.state.expanded = true
            self?.app?.notchOpened()
        }
    }

    func scheduleClose(delay: Double) {
        cancelClose()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.hoverIcon, !self.hoverNotch, !self.hoverPanel else { return }
            self.close()
        }
        closeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func cancelClose() {
        closeWork?.cancel()
        closeWork = nil
    }

    func close() {
        cancelClose()
        hoverPanel = false
        guard state.expanded else { return }
        state.expanded = false
        app?.notchClosed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, !self.state.expanded else { return }
            self.panel?.orderOut(nil)
        }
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
    var notch: NotchController!
    let hoverTracker = HoverTracker()

    let defaults = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["showTitle": false, "mediaKeys": true, "hotkeys": true, "hideAds": true,
                                    "notch": true, "pauseOnSleep": true, "titleLength": 32])
        setupMainMenu()
        setupWeb()
        setupStatusItem()
        setupPopover()
        setupNotch()
        setupSleepWatch()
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

    func popoverDidClose(_ notification: Notification) {
        if notch?.state.expanded != true { setPollInterval(1.5) }
    }

    // MARK: Шторка

    func setupNotch() {
        notch = NotchController(app: self)
        hoverTracker.onChange = { [weak self] inside in self?.notch.iconHover(inside) }
        if let b = statusItem.button {
            b.addTrackingArea(NSTrackingArea(rect: .zero,
                                             options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                             owner: hoverTracker, userInfo: nil))
        }
        if defaults.bool(forKey: "notch") { notch.startMonitors() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.notch.layout() }
    }

    func notchOpened() {
        poll()
        setPollInterval(0.5)
    }

    func notchClosed() {
        if !popover.isShown { setPollInterval(1.5) }
    }

    @objc func toggleNotch() {
        let on = !defaults.bool(forKey: "notch")
        defaults.set(on, forKey: "notch")
        if on { notch.startMonitors() } else { notch.stopMonitors(); notch.close() }
    }

    // MARK: Пауза при закрытии крышки (сон Mac)

    func setupSleepWatch() {
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(macWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wc.addObserver(self, selector: #selector(macDidWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc func macWillSleep() {
        guard defaults.bool(forKey: "pauseOnSleep") else { return }
        pauseNow()
    }

    @objc func macDidWake() {
        guard defaults.bool(forKey: "pauseOnSleep") else { return }
        // на случай, если плеер сам продолжил после пробуждения
        for delay in [0.8, 2.5, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.pauseNow() }
        }
    }

    func pauseNow() {
        webView.evaluateJavaScript(bridgeJS + "\n;window.__ymCmd('pause')") { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.poll() }
        }
    }

    @objc func togglePauseOnSleep() {
        defaults.set(!defaults.bool(forKey: "pauseOnSleep"), forKey: "pauseOnSleep")
    }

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
        notch?.hoverIcon = false
        notch?.close()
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
        settings.addItem(check("Шторка в вырезе экрана при наведении", #selector(toggleNotch), defaults.bool(forKey: "notch")))
        settings.addItem(check("Пауза при закрытии крышки", #selector(togglePauseOnSleep), defaults.bool(forKey: "pauseOnSleep")))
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
            self?.send(.pause)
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
