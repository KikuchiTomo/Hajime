#![forbid(unsafe_code)]

//! すべてのページを PNG に書き出す(--setup --render-snapshots <書き出し先>)．動きを減らす設定で見せる 1 コマを，
//! 明るい・暗い・高コントラストの見た目で描く．詳細設定を開いたページも描く．見本の値で開くので，利用者の設定は読まない

use super::super::ffi::d2d;
use super::*;
use std::path::Path;

/// 高コントラストで描くページの数(部品の種類がそろう，基本の設定の章)
const CONTRAST_CHAPTER: usize = 0;

impl Wizard {
    pub(super) fn write_snapshots(&mut self, directory: &Path) {
        if std::fs::create_dir_all(directory).is_err() {
            return;
        }
        self.animations = false;
        // 光の面の舞台は，落ち着いた形で書き出す
        self.fixed_area = Some(show::STAGE);
        if let Some(show) = &mut self.show {
            show.set_calm(true);
        }
        // 見本の値(sample.json)は既定から変えてある．画面の画像では，初めて開いた人が見る既定の値を出す
        if let Some(model) = self.model.as_mut().filter(|_| self.offline) {
            let _ = model.restore_defaults();
        }
        let looks = [
            ("light", ForcedTheme::Light),
            ("dark", ForcedTheme::Dark),
            ("contrast", ForcedTheme::Contrast),
        ];
        for (name, look) in looks {
            // 舞台の見た目は OS の明暗で変わらない．高コントラストだけ，今までの画面で見せる
            self.theme = if name == "contrast" || self.show.is_none() {
                look.theme(ffi::BASE_DPI)
            } else {
                stage_theme(ffi::BASE_DPI)
            };
            if name == "dark" && self.show.is_some() {
                continue;
            }
            let faces = if name == "contrast" {
                None
            } else {
                self.show
                    .as_ref()
                    .map(|show| std::rc::Rc::clone(&show.faces))
            };
            self.faces = faces;
            self.stage.reset();
            self.write_preparing(directory, name);
            for index in 0..self.guide.pages.len() {
                if name == "contrast" && self.guide.chapter_of(index) != CONTRAST_CHAPTER {
                    continue;
                }
                // 初めて開いたときの見た目にする(前に描いたページを「閲覧済み」にしない)
                self.seen.clear();
                self.enter(index);
                let id = format!("{:02}-{}", index + 1, self.guide.pages[index].id);
                self.write_snapshot(&directory.join(format!("{id}-{name}.png")));
                // 場面ごとの 1 コマも書き出す(動きで伝わるかを，並べて見るため)
                if name == "light" {
                    let shown = self.frame;
                    for (at, frame) in self.stills.clone().into_iter().enumerate() {
                        self.frame = frame;
                        self.write_snapshot(&directory.join(format!("scene-{id}-{}.png", at + 1)));
                    }
                    self.frame = shown;
                }
                if !self.guide.pages[index].more.is_empty() && name == "light" {
                    self.details_open = true;
                    self.write_snapshot(&directory.join(format!("{id}-details-{name}.png")));
                }
            }
        }
    }

    /// 初めから終わりまでを，決めた順に押しながら 60 分の 1 秒ずつ進め，0.1 秒ごとの絵を書き出す(film-<ミリ秒>.png)．
    /// 描くのにかかった時間も書く(film.txt)．動きを直したときに，並べて見るため
    pub(super) fn write_film(&mut self, directory: &Path) {
        const STEP: f64 = 1000.0 / 60.0;
        const EVERY: usize = 6;
        /// 始まりと終わりの場面は，動画にできるように細かく書き出す
        const FINE: usize = 2;
        /// 終わりの場面の前に，ページを見せておく長さ
        const STAY: f64 = 1200.0;
        /// 終わりの場面を動かす長さ
        const ENDING: f64 = 8300.0;
        /// 始まりの場面のあと，ページを見せておく長さ(ミリ秒)と，そのあいだに選ぶもの(時刻と選択肢)
        const PAGES: [(f64, Option<(f64, usize)>); 8] = [
            (9000.0, None),
            (3200.0, None),
            (3600.0, Some((2200.0, 4))),
            (9000.0, None),
            (8200.0, Some((6000.0, 1))),
            (6400.0, Some((2600.0, 6))),
            (4200.0, Some((900.0, 0))),
            (2600.0, None),
        ];
        /// 基本の設定のあとに見せる，機能の紹介のページと長さ
        const TOUR: [(&str, f64); 13] = [
            ("contents", 2000.0),
            ("english", 2400.0),
            ("both", 2400.0),
            ("typo", 3000.0),
            ("tree", 2400.0),
            ("reconvert", 9000.0),
            ("ai", 5600.0),
            ("commands", 12000.0),
            ("kanji-palette", 2400.0),
            ("handwriting", 6800.0),
            ("games", 5600.0),
            ("privacy", 5200.0),
            ("sync", 4400.0),
        ];
        if std::fs::create_dir_all(directory).is_err() {
            return;
        }
        self.animations = true;
        self.fixed_area = Some(show::STAGE);
        self.theme = stage_theme(ffi::BASE_DPI);
        if let Some(model) = &mut self.model {
            let _ = model.restore_defaults();
        }
        self.show = show::Theatre::new(5, false);
        // 透ける所は，書き出した画像でも透明にする
        if let Some(show) = &mut self.show {
            show.set_sheer(true);
        }
        self.faces = self
            .show
            .as_ref()
            .map(|show| std::rc::Rc::clone(&show.faces));
        self.page = 0;
        let mut clock = 0.0;
        let mut costs: Vec<(f64, f64)> = Vec::new();
        self.film_clock = Some(clock);
        self.open_stage();
        let mut count = 0;
        let mut play = |wizard: &mut Self,
                        length: f64,
                        press: Option<(f64, usize)>,
                        clock: &mut f64,
                        fine: bool| {
            let (start, mut press) = (*clock, press);
            while *clock < start + length {
                *clock += STEP;
                wizard.film_clock = Some(*clock);
                if let Some((at, index)) = press.filter(|(at, _)| *clock >= start + at) {
                    let _ = at;
                    press = None;
                    wizard.choose(0, index);
                }
                let began = std::time::Instant::now();
                let every = if fine { FINE } else { EVERY };
                let path = (count % every == 0)
                    .then(|| directory.join(format!("film-{:06}.png", clock.round() as u64)));
                wizard.film_frame(path.as_deref(), *clock);
                if path.is_none() {
                    costs.push((*clock, began.elapsed().as_secs_f64() * 1000.0));
                }
                count += 1;
            }
        };
        for (index, (length, press)) in PAGES.into_iter().enumerate() {
            if index > 0 {
                self.go(index);
            }
            play(self, length, press, &mut clock, index == 0);
        }
        let tour = clock;
        let mut marks = String::new();
        for (id, length) in TOUR {
            if let Some(index) = self.guide.page_index(id) {
                marks += &format!("{id} {clock:.0}\n");
                self.go(index);
                play(self, length, None, &mut clock, false);
            }
        }
        let ready = clock;
        self.go(PAGES.len() - 1);
        play(self, STAY, None, &mut clock, false);
        self.leave();
        play(self, ENDING, None, &mut clock, true);
        // 機能の紹介の終わり
        self.enter(self.guide.pages.len() - 1);
        let scene = self.scene_id(self.page);
        self.show = show::Theatre::new(5, false);
        if let Some(show) = &mut self.show {
            show.set_sheer(true);
            show.step(clock);
            show.settle(scene);
        }
        play(self, STAY, None, &mut clock, false);
        self.leave();
        play(self, ENDING, None, &mut clock, true);
        let mut report = String::new();
        for (from, to, name) in [
            (0.0, 3500.0, "始まりの帯"),
            (3500.0, 7000.0, "字の中へ飛び込む"),
            (7000.0, 8300.0, "窓に集まる"),
            (9000.0, tour, "基本の設定"),
            (tour, ready, "機能の紹介"),
            (clock - ENDING * 2.0 - STAY, clock - ENDING - STAY, "終わり"),
            (clock - ENDING, clock, "機能の紹介の終わり"),
        ] {
            let mut part: Vec<f64> = costs
                .iter()
                .filter(|(at, _)| (from..to).contains(at))
                .map(|(_, cost)| *cost)
                .collect();
            part.sort_by(f64::total_cmp);
            if let Some(last) = part.last() {
                report += &format!(
                    "{name}: 中央値 {:.1} ms  最大 {last:.1} ms  {} 枚\n",
                    part[part.len() / 2],
                    part.len()
                );
            }
        }
        let _ = std::fs::write(directory.join("film.txt"), report + &marks);
    }

    fn film_frame(&mut self, path: Option<&Path>, now: f64) {
        self.advance(now);
        self.update_overlay();
        self.measure_scroll();
        let mut show = self.show.take();
        if let Some(show) = &mut show {
            show.step(now);
            // 書き出さないコマも，かかる時間を測るために描く
            let missing = std::path::PathBuf::new();
            let _ = d2d::write_png(
                &self.graphics,
                show::STAGE,
                1.0,
                show.backdrop(),
                path.unwrap_or(&missing),
                self.stage.pixels(),
                |canvas| {
                    self.paint_show(canvas, show);
                },
            );
        }
        self.show = show;
    }

    /// エンジンの準備が終わるまでの，最初のページ
    fn write_preparing(&mut self, directory: &Path, name: &str) {
        let model = self.model.take();
        self.enter(0);
        self.write_snapshot(&directory.join(format!("preparing-{name}.png")));
        self.model = model;
    }

    fn write_snapshot(&mut self, path: &Path) {
        self.update_overlay();
        self.measure_scroll();
        let now = self.now();
        let (facts, scene) = (self.facts(), self.scene_id(self.page));
        if !self.theme.high_contrast {
            if let Some(mut show) = self.show.take() {
                show.set_facts(facts, now, None);
                show.settle(scene);
                let _ = d2d::write_png(
                    &self.graphics,
                    show::STAGE,
                    1.0,
                    show.backdrop(),
                    path,
                    self.stage.pixels(),
                    |canvas| {
                        self.paint_show(canvas, &mut show);
                    },
                );
                self.show = Some(show);
                return;
            }
        }
        let _ = d2d::write_png(
            &self.graphics,
            (board::WIDTH, board::HEIGHT),
            1.0,
            self.background(),
            path,
            self.stage.pixels(),
            |canvas| self.paint_window(canvas, now),
        );
    }
}
