#![forbid(unsafe_code)]

//! 書いた線を Zinnia(libzinnia)で読む(Windows の handwriting/ffi/recognizer.rs と同じ役)．端末の中だけで読み，通信しない．
//! Linux には OS の手書き認識が無いので，distro のパッケージにある Zinnia と日本語のモデル(tomoe の字形)を，入っていれば使う．
//! 入っていなければ，入れるものをウィンドウに案内する(Outcome::Unavailable)

use super::segment;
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
/// 字を切り分けて読んだときに，ぜんぶを 1 字として読んだ候補を後ろに足す数
const WHOLE_COUNT: usize = 2;

struct Job {
    generation: u64,
    strokes: Vec<Vec<Point>>,
    canvas: (f32, f32),
    timeout: Duration,
}

/// 認識は別のスレッドで行う．モデルを開くのに時間がかかることがあり，ウィンドウのスレッドを止めないため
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

/// 線を読んだ候補．横に並べて書いた字は，字ごとに切り分けて(segment)1 字ずつ読み，つないだ文字列を候補にする．
/// Zinnia は読んでいる途中でやめられないので，timeout を過ぎて読み終えたら候補を捨てる
/// (Windows の認識器が timeout で読むのをやめたときと同じく，候補は空になる)
fn read(recognizer: &zinnia::Recognizer, job: &Job) -> Vec<String> {
    let start = Instant::now();
    let characters = segment::split(&job.strokes, job.canvas.1);
    // Zinnia は，線の位置を欄の幅と高さに対する割合で見る．書く欄は横に長いので，字のまわりの正方形の枠(segment::frame)を欄として渡す
    let read_as_one = |character: &[usize], count: usize| {
        let (side, strokes) = segment::frame(&job.strokes, character, job.canvas.1);
        classify(recognizer, (side, side), &strokes, count)
    };
    let candidates = match characters.as_slice() {
        [] => return Vec::new(),
        [character] => read_as_one(character, CANDIDATE_COUNT),
        _ => {
            let each: Vec<Vec<String>> = characters
                .iter()
                .map(|character| read_as_one(character, CANDIDATE_COUNT))
                .collect();
            let mut combined = segment::combine(&each, CANDIDATE_COUNT);
            // 切り分けが違っていたとき(幅の広い 1 字を書いたとき)のために，ぜんぶを 1 字として読んだ候補も後ろに足す
            let all: Vec<usize> = (0..job.strokes.len()).collect();
            for whole in read_as_one(&all, WHOLE_COUNT) {
                if combined.len() < CANDIDATE_COUNT && !combined.contains(&whole) {
                    combined.push(whole);
                }
            }
            combined
        }
    };
    if start.elapsed() > job.timeout {
        return Vec::new();
    }
    candidates
}

/// canvas(幅と高さ)の欄に書いた線を 1 字として読み，よさそうな順に count 個までの字を返す
fn classify(
    recognizer: &zinnia::Recognizer,
    canvas: (f32, f32),
    strokes: &[Vec<Point>],
    count: usize,
) -> Vec<String> {
    let strokes: Vec<Vec<(i32, i32)>> = strokes
        .iter()
        .filter(|stroke| !stroke.is_empty())
        .map(|stroke| {
            stroke
                .iter()
                .map(|point| (point.x.round() as i32, point.y.round() as i32))
                .collect()
        })
        .collect();
    if strokes.is_empty() {
        return Vec::new();
    }
    let width = canvas.0.round().max(1.0) as usize;
    let height = canvas.1.round().max(1.0) as usize;
    recognizer.classify(width, height, &strokes, count)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(from: (f32, f32), to: (f32, f32)) -> Vec<Point> {
        // Zinnia は線の向きと曲がりを手がかりにするので，途中の点も入れる
        const STEPS: usize = 8;
        (0..=STEPS)
            .map(|step| {
                let t = step as f32 / STEPS as f32;
                Point {
                    x: from.0 + (to.0 - from.0) * t,
                    y: from.1 + (to.1 - from.1) * t,
                }
            })
            .collect()
    }

    fn job(strokes: Vec<Vec<Point>>) -> Job {
        Job {
            generation: 0,
            strokes,
            canvas: (400.0, 100.0),
            timeout: Duration::from_secs(60),
        }
    }

    /// Zinnia と日本語のモデルが入っていれば，横に並べて書いた字を 1 字ずつ読んでつなぐことを確かめる(入っていない機械では確かめない)
    #[test]
    fn 並べて書いた字を続けて読む() {
        let models = MODELS.map(Path::new);
        let Ok(recognizer) = zinnia::Recognizer::open(&LIBRARIES, &models) else {
            return;
        };
        // 「十」(横，縦)
        let ten = vec![
            line((10.0, 50.0), (90.0, 50.0)),
            line((50.0, 10.0), (50.0, 90.0)),
        ];
        assert_eq!(
            read(&recognizer, &job(ten.clone()))
                .first()
                .map(String::as_str),
            Some("十")
        );
        // 「十」の右に「二」(短い横，長い横)
        let mut strokes = ten;
        strokes.push(line((150.0, 30.0), (210.0, 30.0)));
        strokes.push(line((135.0, 75.0), (225.0, 75.0)));
        let candidates = read(&recognizer, &job(strokes));
        assert_eq!(candidates.first().map(String::as_str), Some("十二"));
    }
}
