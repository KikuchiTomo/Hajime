#![forbid(unsafe_code)]

//! 書いた線を Zinnia(libzinnia)で読む(Windows の handwriting/ffi/recognizer.rs と同じ役)．端末の中だけで読み，通信しない．
//! Linux には OS の手書き認識が無いので，distro のパッケージにある Zinnia と日本語のモデル(tomoe の字形)を，入っていれば使う．
//! 入っていなければ，入れるものを窓に案内する(Outcome::Unavailable)

use super::Outcome;
use crate::handwriting::ink::Point;
use linux_ui::zinnia;
use std::ffi::CStr;
use std::path::Path;
use std::sync::mpsc::{self, Receiver, Sender};
use std::time::{Duration, Instant};

/// libzinnia の名前．実行用のパッケージが置く名前(.so.0)を先に試し，開発用のパッケージの名前も試す
const LIBRARIES: [&CStr; 2] = [c"libzinnia.so.0", c"libzinnia.so"];

/// 日本語のモデルの置き場所．distro のパッケージが置く場所だけを見る(利用者が書き換えられる場所からは読まない)．
/// Debian・Ubuntu の tegaki-zinnia-japanese，Fedora の zinnia-tomoe-ja と Arch の zinnia-tomoe，自分でビルドして入れたもの
const MODELS: [&str; 4] = [
    "/usr/share/tegaki/models/zinnia/handwriting-ja.model",
    "/usr/share/zinnia/model/tomoe/handwriting-ja.model",
    "/usr/lib/zinnia/model/tomoe/handwriting-ja.model",
    "/usr/local/lib/zinnia/model/tomoe/handwriting-ja.model",
];

/// 並べる候補の数．候補の行を横に送って見られる数にとどめる
const CANDIDATE_COUNT: usize = 10;

struct Job {
    generation: u64,
    strokes: Vec<Vec<Point>>,
    canvas: (f32, f32),
    timeout: Duration,
}

/// 認識は別のスレッドで行う．モデルを開くのに時間がかかることがあり，窓のスレッドを止めないため
pub struct Recognizer {
    jobs: Sender<Job>,
}

impl Recognizer {
    /// done は認識を終えるたびに認識のスレッドから呼ばれる
    pub fn start(done: impl Fn(u64, Outcome) + Send + 'static) -> std::io::Result<Self> {
        let (jobs, receiver) = mpsc::channel();
        std::thread::Builder::new()
            .name("hajime-handwriting-recognizer".into())
            .spawn(move || run(&receiver, &done))?;
        Ok(Self { jobs })
    }

    /// canvas は書く欄の幅と高さ(線の点と同じ単位)．Zinnia は欄の中での線の位置と大きさを手がかりにする．
    /// timeout を過ぎて読み終えたら，候補を空にする
    pub fn recognize(
        &self,
        generation: u64,
        strokes: Vec<Vec<Point>>,
        canvas: (f32, f32),
        timeout: Duration,
    ) {
        let _ = self.jobs.send(Job {
            generation,
            strokes,
            canvas,
            timeout,
        });
    }
}

fn run(jobs: &Receiver<Job>, done: &dyn Fn(u64, Outcome)) {
    // 開いた認識器はこのスレッドで使い回す．開けなかったときは，あとから入れても使えるよう，次に書いたときにもう一度試す
    let mut recognizer = None;
    while let Ok(mut job) = jobs.recv() {
        // 書き足しのあいだにたまった頼みは，いちばん新しいものだけを読む
        while let Ok(newer) = jobs.try_recv() {
            job = newer;
        }
        if recognizer.is_none() {
            let models = MODELS.map(Path::new);
            recognizer = zinnia::Recognizer::open(&LIBRARIES, &models).ok();
        }
        let outcome = match &recognizer {
            Some(recognizer) => Outcome::Candidates(read(recognizer, &job)),
            None => Outcome::Unavailable,
        };
        done(job.generation, outcome);
    }
}

/// 線を 1 字として読んだ候補．Zinnia は読んでいる途中でやめられないので，timeout を過ぎて読み終えたら候補を捨てる
/// (Windows の認識器が timeout で読むのをやめたときと同じく，候補は空になる)
fn read(recognizer: &zinnia::Recognizer, job: &Job) -> Vec<String> {
    let strokes: Vec<Vec<(i32, i32)>> = job
        .strokes
        .iter()
        .filter(|stroke| !stroke.is_empty())
        .map(|stroke| {
            stroke
                .iter()
                .map(|point| (point.x.round() as i32, point.y.round() as i32))
                .collect()
        })
        .collect();
    let width = job.canvas.0.round().max(1.0) as usize;
    let height = job.canvas.1.round().max(1.0) as usize;
    if strokes.is_empty() {
        return Vec::new();
    }
    let start = Instant::now();
    let candidates = recognizer.classify(width, height, &strokes, CANDIDATE_COUNT);
    if start.elapsed() > job.timeout {
        return Vec::new();
    }
    candidates
}
