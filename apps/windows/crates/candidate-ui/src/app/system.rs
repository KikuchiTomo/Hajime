//! OS の外観(ライト・ダーク・アクセントカラー・ハイコントラスト・アニメーション)を読む．
//! OS から読む部分は OS ごとのモジュール(Windows はレジストリ，Linux は GTK と GSettings)，ここは読んだ値を覚える部分

use crate::theme::SystemLook;
use std::sync::atomic::{AtomicU64, Ordering};

#[cfg(target_os = "linux")]
#[path = "linux/system.rs"]
mod os;
#[cfg(windows)]
#[path = "system_windows.rs"]
mod os;

pub use os::{look, reduce_motion, screen_reader};

/// 読んだ OS の外観とアニメーション効果の設定を覚えておく．打つたびやアニメーションのフレームごとにレジストリを読まないように．
/// OS が設定の変化を知らせたとき(WM_SETTINGCHANGE など)と，候補のウィンドウを消したときに忘れ，次に要るときに読み直す
#[derive(Debug, Default)]
pub struct SystemCache {
    /// 読んだ値と，読んだときの設定の世代(settings_generation)
    read: Option<(SystemLook, bool, u64)>,
}

/// OS が設定の変化を知らせた回数．覚えた値は，読んだときからこれが進んでいたら読み直す
static GENERATION: AtomicU64 = AtomicU64::new(0);

/// OS が設定の変化を知らせた(ウィンドウの手続きが WM_SETTINGCHANGE などで呼ぶ)
pub fn settings_changed() {
    GENERATION.fetch_add(1, Ordering::Relaxed);
}

/// 今の設定の世代．変化を知らせるたびに進む
pub fn settings_generation() -> u64 {
    GENERATION.load(Ordering::Relaxed)
}

impl SystemCache {
    fn read(&mut self) -> (SystemLook, bool) {
        let generation = settings_generation();
        match self.read {
            Some((look, reduce, read)) if read == generation => (look, reduce),
            _ => {
                let read = (look(false), reduce_motion());
                self.read = Some((read.0, read.1, generation));
                read
            }
        }
    }

    /// look と同じ(覚えた値を返す)
    pub fn look(&mut self, backdrop: bool) -> SystemLook {
        SystemLook {
            backdrop,
            ..self.read().0
        }
    }

    /// reduce_motion と同じ(覚えた値を返す)
    pub fn reduce_motion(&mut self) -> bool {
        self.read().1
    }

    /// 覚えた値を忘れる．次に尋ねたときに OS から読み直す
    pub fn forget(&mut self) {
        self.read = None;
    }
}
