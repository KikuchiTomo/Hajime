// Hajime IME の候補ウィンドウを，GNOME Shell の中で入力位置に出す拡張．
// Wayland では，ほかのアプリの入力位置に自分のウィンドウを置けるのは GNOME Shell だけなので，IBus のエンジン(ibus-engine-hajime)が
// 描いた候補ウィンドウの画像を D-Bus で受け取り，GNOME Shell が知っている入力位置の下に貼る．押した位置はエンジンに知らせる．
// 画像は覚えない・書き出さない(貼っているあいだだけ持つ)．通信はセッションの D-Bus の中だけ

import Clutter from 'gi://Clutter';
import Cogl from 'gi://Cogl';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {getIBusManager} from 'resource:///org/gnome/shell/misc/ibusManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {getInputSourceManager} from 'resource:///org/gnome/shell/ui/status/keyboard.js';

const BUS_NAME = 'men.haji.IME.Shell';
const OBJECT_PATH = '/men/haji/IME/Shell';
const INTERFACE = `
<node>
  <interface name="men.haji.IME.Shell">
    <method name="Show">
      <arg type="ay" name="pixels" direction="in"/>
      <arg type="i" name="width" direction="in"/>
      <arg type="i" name="height" direction="in"/>
      <arg type="i" name="scale" direction="in"/>
      <arg type="(iiii)" name="body" direction="in"/>
      <arg type="b" name="follows" direction="in"/>
    </method>
    <method name="Begin"/>
    <method name="Announce">
      <arg type="s" name="text" direction="in"/>
    </method>
    <method name="Hide"/>
    <method name="SelectInputSource">
      <arg type="b" name="selected" direction="out"/>
    </method>
    <property name="Scale" type="i" access="read"/>
    <property name="Application" type="s" access="read"/>
    <property name="Window" type="s" access="read"/>
    <signal name="Pressed">
      <arg type="d" name="x"/>
      <arg type="d" name="y"/>
    </signal>
  </interface>
</node>`;

// 画像の 1 画素のバイト数(B・G・R・A．乗算済みのアルファ)
const BYTES_PER_PIXEL = 4;
// 受け取る画像の辺の上限(画素)．ブリッジが描く画像の上限と同じ
const MAXIMUM_SIDE = 4096;
// 受け取る拡大率の上限
const MAXIMUM_SCALE = 4;
// 入力位置の上に出すときの，行とのすき間(論理ピクセル)．下に出すときのすき間は画像の上の余白に入っている
const GAP_ABOVE = 2;
// マウスの左のボタン
const PRIMARY_BUTTON = 1;
// 読み上げの知らせの強さ(AtkLive の ATK_LIVE_ASSERTIVE)．前の読み上げを打ち切って読む
const LIVE_ASSERTIVE = 2;

export default class HajimeExtension extends Extension {
    enable() {
        // 拡張の一覧が続けて変わると，GNOME Shell は，有効にし終える前にもう一度 enable を呼ぶことがある
        if (this._exported)
            return;
        // 画像を貼る板．板の上のマウスの操作は GNOME Shell が受ける(下のウィンドウには渡らない)．押した場所が候補かどうかはエンジンが決める
        this._picture = new St.Widget({visible: false, reactive: true});
        this._picture.connect('button-press-event', (_actor, event) => this._pressed(event));
        // 置き方の指定は渡さない(GNOME Shell 50 で，X11 のための指定 affectsInputRegion が無くなった．既定のままでよい)
        Main.layoutManager.addTopChrome(this._picture);
        this._shown = null;
        // 入力中の文字の頭．組み立てを始めてから入力位置が通った，その行のいちばん左の場所
        this._anchor = null;

        this._context = St.ThemeContext.get_for_stage(global.stage);
        this._scaleChanged = this._context.connect('notify::scale-factor', () => this._announceScale());
        this._monitorsChanged = Main.layoutManager.connect('monitors-changed', () => this._announceScale());

        // GNOME Shell は，IBus が知らせる入力位置に，見えない目印(候補の一覧を置く基準)を置く．目印が動くのを見て入力位置を知る
        this._cursorActor = getIBusManager()?._candidatePopup?._dummyCursor ?? null;
        this._cursorMoved = ['notify::x', 'notify::y'].map(signal =>
            this._cursorActor?.connect(signal, () => this._cursorChanged()) ?? 0);

        // 入力先のアプリの名前を知らせる．Wayland では，IBus には GNOME Shell の名前しか届かない
        this._focusChanged = global.display.connect('notify::focus-window', () => this._announceApplication());

        this._exported = Gio.DBusExportedObject.wrapJSObject(INTERFACE, this);
        this._exported.export(Gio.DBus.session, OBJECT_PATH);
        this._name = Gio.bus_own_name_on_connection(
            Gio.DBus.session, BUS_NAME, Gio.BusNameOwnerFlags.NONE, null, null);
    }

    disable() {
        if (!this._exported)
            return;
        Gio.bus_unown_name(this._name);
        this._exported.unexport();
        this._exported = null;
        for (const handler of this._cursorMoved) {
            if (handler)
                this._cursorActor.disconnect(handler);
        }
        this._cursorActor = null;
        global.display.disconnect(this._focusChanged);
        Main.layoutManager.disconnect(this._monitorsChanged);
        this._context.disconnect(this._scaleChanged);
        this._context = null;
        Main.layoutManager.removeChrome(this._picture);
        this._picture.destroy();
        this._picture = null;
        this._shown = null;
    }

    // 舞台の 1 論理ピクセルの長さ(拡大率を舞台の単位に掛ける設定では 2 など)
    get _unit() {
        return this._context.scale_factor;
    }

    // 画像を描いてもらう拡大率(1 論理ピクセルの画素の数)．画面ごとに拡大する設定では，いちばん大きい画面に合わせる
    get Scale() {
        let scale = this._unit;
        const monitors = global.display.get_n_monitors();
        for (let index = 0; index < monitors; index++)
            scale = Math.max(scale, Math.ceil(global.display.get_monitor_scale(index)));
        return Math.min(scale, MAXIMUM_SCALE);
    }

    _announceScale() {
        this._exported?.emit_property_changed('Scale', new GLib.Variant('i', this.Scale));
    }

    // 入力先のウィンドウのアプリの名前(Wayland の app_id か X11 の WM_CLASS)．ウィンドウが無ければ空．
    // 除外設定と，アプリごとの入力モードに使う．ウィンドウの題名は渡さない
    get Application() {
        return global.display.focus_window?.get_wm_class() ?? '';
    }

    // 入力先のウィンドウを見分ける値(GNOME Shell がウィンドウを開いた順に付ける番号)．ウィンドウが無ければ空
    get Window() {
        return `${global.display.focus_window?.get_stable_sequence() ?? ''}`;
    }

    // エンジンは，アプリの名前の知らせで入力先を読み直すので，ウィンドウを先に知らせる
    _announceApplication() {
        this._exported?.emit_property_changed('Window', new GLib.Variant('s', this.Window));
        this._exported?.emit_property_changed('Application', new GLib.Variant('s', this.Application));
    }

    // 入力ソースを Hajime IME に切り替える(初期設定で，入力ソースに加えたあとに呼ぶ)．入力ソースに無ければ false
    SelectInputSource() {
        const sources = Object.values(getInputSourceManager().inputSources);
        const source = sources.find(({type, id}) => type === 'ibus' && id === 'hajime');
        source?.activate(true);
        return source !== undefined;
    }

    // 文字の組み立てを始める．入力中の文字の頭を覚え直す
    Begin() {
        this._anchor = null;
    }

    // エンジンが描いた画像を入力位置に出す．width・height は画素の数，scale は画像の拡大率，body は本体の枠(論理ピクセル)．
    // follows なら入力位置(カーソル．変換中は選んでいる文節)に付いていく．そうでなければ入力中の文字の頭に置く
    Show(pixels, width, height, scale, body, follows) {
        const valid = width > 0 && height > 0 && width <= MAXIMUM_SIDE && height <= MAXIMUM_SIDE &&
            scale >= 1 && scale <= MAXIMUM_SCALE &&
            pixels.length === width * height * BYTES_PER_PIXEL;
        if (!valid) {
            this.Hide();
            return;
        }
        const stride = width * BYTES_PER_PIXEL;
        const bytes = new GLib.Bytes(pixels);
        try {
            this._picture.set_content(this._content(bytes, width, height, stride));
        } catch (error) {
            console.error(`Hajime IME: 候補ウィンドウの絵を貼れません: ${error.message}`);
            this.Hide();
            return;
        }
        const unit = this._unit;
        const [x, y, bodyWidth, bodyHeight] = body;
        this._shown = {
            follows,
            width: width / scale * unit,
            height: height / scale * unit,
            body: {x: x * unit, y: y * unit, width: bodyWidth * unit, height: bodyHeight * unit},
        };
        this._picture.set_size(this._shown.width, this._shown.height);
        this._place();
        this._picture.show();
    }

    // スクリーンリーダーに text を読み上げてもらう(GNOME Shell が，ログインの画面などで使っているのと同じ知らせ)．
    // この知らせを持たない版の GNOME Shell では何もしない
    Announce(text) {
        try {
            this._picture.get_accessible()?.emit('notification', text, LIVE_ASSERTIVE);
        } catch (_error) {
            // 読み上げの知らせが無い
        }
    }

    Hide() {
        this._shown = null;
        this._picture.hide();
        this._picture.set_content(null);
    }

    // 画素から，板に貼る中身を作る．Clutter.Image は GNOME 48 で無くなり，St.ImageContent が画素を受け取るようになった
    _content(bytes, width, height, stride) {
        const format = Cogl.PixelFormat.BGRA_8888_PRE;
        if (Clutter.Image) {
            const image = new Clutter.Image();
            image.set_bytes(bytes, format, width, height, stride);
            return image;
        }
        const image = St.ImageContent.new_with_preferred_size(width, height);
        const context = global.stage.context.get_backend().get_cogl_context();
        image.set_bytes(context, bytes, format, width, height, stride);
        return image;
    }

    // 入力位置が動いた．入力中の文字の頭を覚える: アプリは入力位置を 1 つ遅れて知らせることがあり，組み立てを始めたときの
    // 入力位置は当てにならないので，組み立てのあいだに入力位置が通った，その行のいちばん左の場所を頭とみなす
    // (打っているあいだは右へ進み，変換すると先頭の文節に戻る)
    _cursorChanged() {
        const cursor = this._cursor();
        if (!cursor)
            return;
        const moved = !this._anchor || !this._sameLine(cursor, this._anchor) || cursor.x < this._anchor.x;
        if (moved)
            this._anchor = cursor;
        if (this._shown && (this._shown.follows || moved))
            this._place();
    }

    // 2 つの入力位置が同じ行にあるか．同じ行でも，英字(打ちかけのローマ字)とかなでは書体が違い，枠の上の端と高さが数画素変わるので，
    // 上の端の値ではなく，枠の高さの真ん中が相手の枠に入るかで比べる
    _sameLine(cursor, anchor) {
        const middle = cursor.y + cursor.height / 2;
        return middle >= anchor.y && middle <= anchor.y + anchor.height;
    }

    // GNOME Shell が覚えている入力位置(舞台の上の枠)．分からなければ null
    _cursor() {
        const cursor = this._cursorActor;
        if (!cursor)
            return null;
        // 目印は画面全体を覆う uiGroup の子なので，置いた位置がそのまま舞台の上の位置．get_transformed_position は，動いた直後には
        // 配置し直す前の位置を返す(開いたばかりのウィンドウで，前の位置を入力中の文字の頭と取り違える)ので使わない
        const {x, y, width, height} = cursor;
        return {x, y, width, height};
    }

    // 画像を基準の位置(入力位置か，入力中の文字の頭)の行のすぐ下に置く(本体の左の端を基準にそろえる)．下に入らなければ上に，右にはみ出すなら左へ寄せる
    _place() {
        if (!this._shown)
            return;
        const cursor = this._shown.follows ? this._cursor() : this._anchor ?? this._cursor();
        if (!cursor)
            return;
        const {body} = this._shown;
        const monitor = Main.layoutManager.monitors.find(candidate =>
            cursor.x >= candidate.x && cursor.x < candidate.x + candidate.width &&
            cursor.y >= candidate.y && cursor.y < candidate.y + candidate.height) ??
            Main.layoutManager.primaryMonitor;
        let x = cursor.x - body.x;
        let y = cursor.y + cursor.height;
        if (monitor) {
            const right = monitor.x + monitor.width;
            const bottom = monitor.y + monitor.height;
            if (y + body.y + body.height > bottom)
                y = cursor.y - GAP_ABOVE * this._unit - body.y - body.height;
            x = Math.max(monitor.x - body.x, Math.min(x, right - body.x - body.width));
            y = Math.max(monitor.y - body.y, y);
        }
        this._picture.set_position(Math.round(x), Math.round(y));
    }

    // 画像を押した．画像の中の位置(論理ピクセル)をエンジンに知らせる
    _pressed(event) {
        if (event.get_button() !== PRIMARY_BUTTON || !this._shown)
            return Clutter.EVENT_PROPAGATE;
        const [stageX, stageY] = event.get_coords();
        const [ok, x, y] = this._picture.transform_stage_point(stageX, stageY);
        if (ok) {
            const unit = this._unit;
            this._exported.emit_signal('Pressed', new GLib.Variant('(dd)', [x / unit, y / unit]));
        }
        return Clutter.EVENT_STOP;
    }
}
