// 通しの試験(tools/linux/e2e/run-gnome.sh)のあいだだけ使う拡張．試験のスクリプトが D-Bus で画面を撮れるようにする．
// 配布物には入れない

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

export default class HajimeE2EExtension extends Extension {
    enable() {
        this._before = global.context.unsafe_mode;
        global.context.unsafe_mode = true;
    }

    disable() {
        global.context.unsafe_mode = this._before;
    }
}
