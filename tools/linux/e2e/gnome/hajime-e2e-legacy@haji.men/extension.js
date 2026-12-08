// 通しの試験(tools/linux/e2e/run-gnome.sh)のあいだだけ使う拡張(GNOME Shell 42〜44 の作り)．
// 試験のスクリプトが D-Bus で画面を撮れるようにする．配布物には入れない

class HajimeE2EExtension {
    enable() {
        this._before = global.context.unsafe_mode;
        global.context.unsafe_mode = true;
    }

    disable() {
        global.context.unsafe_mode = this._before;
    }
}

function init() {
    return new HajimeE2EExtension();
}
