# 入口はすべてここ．中身はまだ検査だけ(core と apps を作ったら build と test を足す)
PYTHON ?= python3 -I
# Zenzai モデルの置き場所．既定は tools/models/fetch_zenzai.sh と同じリポジトリの 1 つ上の models/
MODELS_DIR ?= $(abspath $(CURDIR)/../models)
ZENZAI_MODEL ?= $(MODELS_DIR)/zenz-v3.2-small-Q5_K_M.gguf
JINEN_MODEL ?= $(MODELS_DIR)/jinen-v2-small-Q5_K_M.gguf
# 自前のモデル nihongoKit(アプリの既定で使うモデル．取得元とハッシュは tools/models/fetch_zenzai.sh)
NIHONGOKIT_MODEL ?= $(MODELS_DIR)/nihongoKit-matsu-ema48000-Q4_K_M.gguf
# かな漢字変換の辞書(hajime-dictionary)．tools/dictionary/fetch_dictionary.sh が MODELS_DIR に展開する
BUNDLED_DICTIONARY ?= $(MODELS_DIR)/hajime-dictionary-0.6.2/Dictionary
# 評価用のデータ(AJIMEE-Bench)の置き場所．リポジトリに入れられないライセンスなので，1 つ上の evaluation/ に置く
EVALUATION_DIR ?= $(abspath $(CURDIR)/../evaluation)

.PHONY: llama-linux test-debug-linux test-zenzai-linux build-linux stage-linux e2e-linux package-linux verify-linux verify-wayland-linux verify-gnome-linux fetch-models fetch-evaluation evaluate evaluate-operations evaluate-mixed evaluate-nasal evaluate-all release-metrics evaluate-engines setup check test test-debug test-zenzai tokens onboarding onboarding-scenes check-onboarding-scenes protocol settings-catalog site site-serve build-macos package-macos install-macos dev-macos uninstall-dev-macos uninstall-macos try english-terms

setup:
	mise install

# Zenzai モデルとかな漢字変換の辞書を取得してハッシュを確かめる(docs/dev/adr/0006-zenzai.md)
fetch-models:
	tools/models/fetch_zenzai.sh "$(MODELS_DIR)"
	tools/dictionary/fetch_dictionary.sh "$(MODELS_DIR)"

check:
	$(PYTHON) tools/check/check_skills.py
	$(PYTHON) tools/check/check_strings.py
	$(PYTHON) tools/check/check_settings_fields.py
	$(PYTHON) tools/check/check_modal_panels.py
	$(PYTHON) .claude/skills/hajime-architecture/scripts/check_layers.py
	$(PYTHON) tools/tokens/check_contrast.py
	$(PYTHON) tools/check/check_spacing.py
	$(PYTHON) tools/check/check_dictionary_version.py
	$(PYTHON) tools/protocol/generate.py --check
	$(PYTHON) tools/tokens/generate_swift.py --check
	$(PYTHON) tools/tokens/generate_rust.py --check
	$(PYTHON) tools/onboarding/generate.py --check
	$(PYTHON) tools/release/changelog.py check
	$(PYTHON) -m unittest discover -s tools/evaluation -p 'test_*.py'
	$(PYTHON) -m unittest discover -s tools/release -p 'test_*.py'

# モデルがあれば本物の Zenzai のテストも動かす．無ければ飛ばしたことを最後に出す
test: test-debug
	@if [ -f "$(ZENZAI_MODEL)" ]; then \
		$(MAKE) --no-print-directory test-zenzai; \
	else \
		swift test --package-path core -c release --filter LatencyProbeTests && \
		printf '\n注意: Zenzai モデルが無いので，本物の Zenzai のテストを飛ばし，処理時間は Zenzai なしで測りました\n  モデルの場所: %s\n  make fetch-models で取得してから make test を動かし直してください\n\n' "$(ZENZAI_MODEL)" >&2; \
	fi

# Debug ビルドのテスト．本物の Zenzai のテストはデバッグビルドでは遅すぎるので，ここでは飛ばして test-zenzai で動かす
test-debug:
	env -u HAJIME_ZENZAI_MODEL swift test --package-path core

# 本物の Zenzai のテストと処理時間(R-01)を Release で動かす．モデルが無ければ失敗する(CI はこちらを使う)．
# CI の macOS は，長いテストを別の仕事に分ける(ci.yml の core-ai-macos)．分けるときは ZENZAI_TESTS に swift test の絞り込みを渡す
ZENZAI_TESTS ?= --filter HajimeEngineTests

test-zenzai:
	@test -f "$(ZENZAI_MODEL)" || { echo "Zenzai モデルがありません: $(ZENZAI_MODEL)．make fetch-models で取得してください" >&2; exit 1; }
	@dictionary=; if [ -d "$(BUNDLED_DICTIONARY)" ]; then dictionary="HAJIME_BUNDLED_DICTIONARY=$(abspath $(BUNDLED_DICTIONARY))"; fi; \
	jinen=; if [ -f "$(JINEN_MODEL)" ]; then jinen="HAJIME_JINEN_MODEL=$(abspath $(JINEN_MODEL))"; fi; \
	env HAJIME_ZENZAI_MODEL="$(abspath $(ZENZAI_MODEL))" $$dictionary $$jinen swift test --package-path core -c release $(ZENZAI_TESTS)

# Linux 版(docs/dev/adr/0012-linux.md)．Linux の機械か，tools/linux/dev.sh の中で動かす．
# Zenzai が使う llama.cpp は tools/linux/build_llama.sh でビルドし，リンクと実行のときにその場所を探させる
LLAMA_DIR ?= $(CURDIR)/build/linux/llama
LINUX_SWIFT_FLAGS = -Xlinker -L$(abspath $(LLAMA_DIR))

llama-linux:
	tools/linux/build_llama.sh "$(LLAMA_DIR)"

test-debug-linux:
	env -u HAJIME_ZENZAI_MODEL LD_LIBRARY_PATH="$(abspath $(LLAMA_DIR))" swift test --package-path core $(LINUX_SWIFT_FLAGS)

test-zenzai-linux:
	@test -f "$(ZENZAI_MODEL)" || { echo "Zenzai モデルがありません: $(ZENZAI_MODEL)．make fetch-models で取得してください" >&2; exit 1; }
	@dictionary=; if [ -d "$(BUNDLED_DICTIONARY)" ]; then dictionary="HAJIME_BUNDLED_DICTIONARY=$(abspath $(BUNDLED_DICTIONARY))"; fi; \
	jinen=; if [ -f "$(JINEN_MODEL)" ]; then jinen="HAJIME_JINEN_MODEL=$(abspath $(JINEN_MODEL))"; fi; \
	env HAJIME_ZENZAI_MODEL="$(abspath $(ZENZAI_MODEL))" $$dictionary $$jinen LD_LIBRARY_PATH="$(abspath $(LLAMA_DIR))" swift test --package-path core -c release $(LINUX_SWIFT_FLAGS) --filter HajimeEngineTests

# エンジン・候補ウィンドウ・設定の画面・Fcitx 5 のアドオン・IBus のエンジンを Release でビルドする
LINUX_BUILD ?= $(CURDIR)/build/linux
build-linux:
	swift build --package-path core -c release $(LINUX_SWIFT_FLAGS)
	cd apps/windows && cargo build --locked --release -p candidate-ui -p settings
	cmake -S apps/linux/fcitx5 -B "$(LINUX_BUILD)/fcitx5" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr
	cmake --build "$(LINUX_BUILD)/fcitx5"
	cmake -S apps/linux/ibus -B "$(LINUX_BUILD)/ibus" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DHAJIME_PREFIX="$(LINUX_BUILD)/stage"
	cmake --build "$(LINUX_BUILD)/ibus"

# 配布物の中身を集める．エンジンと候補ウィンドウとモデルは $(LINUX_BUILD)/stage，Fcitx 5 のアドオンは $(LINUX_BUILD)/root(/usr の下の配置)
stage-linux: build-linux
	LLAMA_DIR="$(LLAMA_DIR)" MODELS_DIR="$(MODELS_DIR)" tools/linux/stage.sh "$(LINUX_BUILD)/stage"
	rm -rf "$(LINUX_BUILD)/root"
	DESTDIR="$(LINUX_BUILD)/root" cmake --install "$(LINUX_BUILD)/fcitx5"

# 仮想の画面(Xvfb)で Fcitx 5(続けて IBus)・エンジン・候補ウィンドウ・GTK の入力欄を動かし，打鍵から確定までを通しで確かめる．画面は $(LINUX_BUILD)/e2e と e2e-ibus に書き出す
e2e-linux: stage-linux
	HAJIME_E2E_ANNOUNCE=1 tools/linux/e2e/run.sh "$(LINUX_BUILD)/stage" "$(LINUX_BUILD)/root" "$(LINUX_BUILD)/e2e"
	HAJIME_E2E_FRAMEWORK=ibus HAJIME_IBUS_ENGINE="$(LINUX_BUILD)/ibus/ibus-engine-hajime" tools/linux/e2e/run.sh "$(LINUX_BUILD)/stage" "$(LINUX_BUILD)/root" "$(LINUX_BUILD)/e2e-ibus"

# 配布物(.deb・.rpm・Arch 向けの tar と PKGBUILD)を，ビルド用の環境(Ubuntu 22.04 の Docker)の中で作る．出力は build/linux-package/dist
package-linux:
	tools/linux/package-in-docker.sh "$(CURDIR)/build/linux-package/dist"

# 作った配布物を distro のコンテナに入れて，通しの試験を動かす．DISTRO=ubuntu-22.04|ubuntu-24.04|debian-12|fedora|archlinux
DISTRO ?= ubuntu-24.04
verify-linux:
	tools/linux/verify_package.sh "$(DISTRO)" "$(CURDIR)/build/linux-package/dist" "$(CURDIR)/build/linux-package/shots-$(DISTRO)"

# 作った .deb を Debian 13 のコンテナに入れて，Wayland(sway)の通しの試験を動かす(入力位置のウィンドウを出せる sway 1.10 以降が要る)
verify-wayland-linux:
	tools/linux/verify_wayland.sh "$(CURDIR)/build/linux-package/dist" "$(CURDIR)/build/linux-package/shots-wayland"

# 作った .deb を Ubuntu 24.04 のコンテナに入れて，GNOME(Wayland．画面の無い GNOME Shell)の通しの試験を動かす
verify-gnome-linux:
	tools/linux/verify_gnome.sh "$(CURDIR)/build/linux-package/dist" "$(CURDIR)/build/linux-package/shots-gnome"

# 公式サイト(apps/docs-site)．出力先は make site SITE_OUT=<ディレクトリ> で変えられる
SITE_OUT ?= $(CURDIR)/apps/docs-site/public

site:
	cd apps/docs-site && hugo --gc --minify --destination "$(abspath $(SITE_OUT))"

site-serve:
	cd apps/docs-site && hugo server

# ビルドしたアプリは LaunchServices の登録から外す．入れた Hajime IME が入力ソースから外れないようにする(tools/macos/unregister_builds.sh)
build-macos:
	cd apps/macos && xcodegen generate --quiet && xcodebuild -project Hajime.xcodeproj -scheme Hajime -configuration Release -destination "generic/platform=macOS" -derivedDataPath build build -quiet
	tools/macos/unregister_builds.sh

# 配布物(.pkg)を作る．署名と公証は使える証明書と設定があるときだけ(tools/macos/package.sh)
package-macos:
	tools/macos/package.sh

# 本番を入れる．入力メニューの名前を変えるときは make install-macos NAME="好きな名前"
install-macos:
	HAJIME_NAME="$(NAME)" tools/macos/install.sh Release

uninstall-macos:
	tools/macos/uninstall.sh Release

# 開発版(Hajime Dev)を入れる．本番と並べて試せる．何度でも入れ直せる
dev-macos:
	HAJIME_NAME="$(NAME)" tools/macos/install.sh Dev

# 開発版を消す．学習データと設定も消すときは make uninstall-dev-macos PURGE=--purge
uninstall-dev-macos:
	tools/macos/uninstall.sh Dev $(PURGE)

# 入力メソッドとして入れずに，ターミナルで変換を試す
try:
	swift run --package-path core -c release hajime-playground

# 英語の語の辞書(R-24)の語ごとに，小文字で打ったときの読みと候補の先頭を出す．語を足したら，日本語の語を打った人に英語の語が先に出ないか見る
english-terms:
	@swift run --package-path core -c release hajime-playground --english-terms data/english/english-terms.txt 2>/dev/null

# 日本語の文に混ざる英字(コマンド名・製品名・ファイル名)と「ん」の打ち方を，ローマ字入力でアプリと同じ道筋(英語の語の辞書・打鍵が止まったとき・
# 打ち間違いの見直し)に流し，種別ごとの正解の数を出す(R-02)．× の行と Enter の前の表示も出す．Zenzai モデルと辞書があれば使う．
# Linux では llama.cpp の場所(LLAMA_DIR)をリンクと実行のときに探させる
evaluate-mixed:
	@flags=; if [ "$$(uname)" = Linux ]; then flags="$(LINUX_SWIFT_FLAGS)"; export LD_LIBRARY_PATH="$(abspath $(LLAMA_DIR))"; fi; \
	swift build --package-path core -c release --product hajime-playground $$flags && \
	options=; if [ -f "$(ZENZAI_MODEL)" ]; then options="--zenzai $(abspath $(ZENZAI_MODEL))"; fi; \
	dictionary=$${DICTIONARY:-$(BUNDLED_DICTIONARY)}; if [ -d "$$dictionary" ]; then options="$$options --dictionary $$(cd "$$dictionary" && pwd)"; fi; \
	bin=$$(swift build --package-path core -c release --show-bin-path $$flags); \
	"$$bin/hajime-playground" --evaluate-language core/Evaluation/romaji-mixed.tsv --input-style romaji --as-app --shows-marked $$options 2>/dev/null \
		| grep -E '^(×|種別|正解)'

# 「nn」のあとの母音を な行のつもりで打った入力(konnichiha・minna)に，補正の提案(「もしかして」と Space の候補)が出た割合・正しい割合・
# 候補の順位と，打ったとおりが正しい行(kannei・konnya)に余計に出た割合を測る(R-01・R-02)．Zenzai モデルと辞書があれば使う
evaluate-nasal:
	@flags=; if [ "$$(uname)" = Linux ]; then flags="$(LINUX_SWIFT_FLAGS)"; export LD_LIBRARY_PATH="$(abspath $(LLAMA_DIR))"; fi; \
	swift build --package-path core -c release --product hajime-playground $$flags && \
	options=; if [ -f "$(ZENZAI_MODEL)" ]; then options="--zenzai $(abspath $(ZENZAI_MODEL))"; fi; \
	dictionary=$${DICTIONARY:-$(BUNDLED_DICTIONARY)}; if [ -d "$$dictionary" ]; then options="$$options --dictionary $$(cd "$$dictionary" && pwd)"; fi; \
	bin=$$(swift build --package-path core -c release --show-bin-path $$flags); \
	"$$bin/hajime-playground" --evaluate-nasal core/Evaluation/nasal-suggestion.tsv $$options 2>/dev/null | grep -E '^(==|  |見直し)'

# リポジトリにある評価セット(core/Evaluation/)と，make fetch-evaluation で取得する評価セットを，1 回のビルドで全部測る(R-25)．
# 文と語彙の変換・日本語に混ざる英字(ローマ字入力)・英字入力(自動)・打ち間違いの補正の順に，まとめの行だけを出す．
# アプリの既定と同じく nihongoKit があればそれだけを使い(Zenzai と Jinen は使わない)，無ければ Zenzai モデル・Jinen モデルがあれば使う．
# 辞書があれば使い，マシンの負荷で結果が変わらないよう言語モデルの結果を必ず待つ(--wait-for-models)．
# 取得していない評価セットは飛ばす．DICTIONARY=<ディレクトリ> で辞書を差し替えられる
evaluate-all:
	@flags=; if [ "$$(uname)" = Linux ]; then flags="$(LINUX_SWIFT_FLAGS)"; export LD_LIBRARY_PATH="$(abspath $(LLAMA_DIR))"; fi; \
	swift build --package-path core -c release --product hajime-playground $$flags && \
	options="--wait-for-models"; if [ -f "$(NIHONGOKIT_MODEL)" ]; then options="$$options --nihongokit $(abspath $(NIHONGOKIT_MODEL))"; \
	elif [ -f "$(ZENZAI_MODEL)" ]; then options="$$options --zenzai $(abspath $(ZENZAI_MODEL))"; \
		if [ -f "$(JINEN_MODEL)" ]; then options="$$options --jinen $(abspath $(JINEN_MODEL))"; fi; fi; \
	dictionary=$${DICTIONARY:-$(BUNDLED_DICTIONARY)}; if [ -d "$$dictionary" ]; then options="$$options --dictionary $$(cd "$$dictionary" && pwd)"; fi; \
	bin=$$(swift build --package-path core -c release --show-bin-path $$flags); \
	for file in core/Evaluation/conversion-*.tsv "$(EVALUATION_DIR)/ajimee.tsv" "$(EVALUATION_DIR)/tatoeba.tsv" core/Evaluation/vocabulary-*.tsv; do \
		[ -f "$$file" ] || { echo "== $$file がありません(make fetch-evaluation で取得)"; continue; }; \
		echo "== $$file"; \
		"$$bin/hajime-playground" --evaluate "$$file" $$options 2>/dev/null | tail -1; \
	done; \
	echo "== core/Evaluation/romaji-mixed.tsv"; \
	"$$bin/hajime-playground" --evaluate-language core/Evaluation/romaji-mixed.tsv --input-style romaji --as-app $$options 2>/dev/null | grep -E '^(種別|正解)'; \
	echo "== core/Evaluation/english-auto.tsv"; \
	"$$bin/hajime-playground" --evaluate-language core/Evaluation/english-auto.tsv $$options 2>/dev/null | tail -1; \
	echo "== core/Evaluation/typo-correction.tsv"; \
	"$$bin/hajime-playground" --evaluate-typo core/Evaluation/typo-correction.tsv $$options 2>/dev/null | tail -3

# AJIMEE-Bench を取得してハッシュを確かめ，評価用の TSV にする
fetch-evaluation:
	tools/evaluation/fetch_ajimee.sh "$(EVALUATION_DIR)"
	tools/evaluation/fetch_tatoeba.sh "$(EVALUATION_DIR)"

# かな漢字変換の正解率・上位の候補に正解が入った割合・MinCER を，文(conversion-basic・conversion-everyday・AJIMEE-Bench・Tatoeba)と語彙(vocabulary-*)で測る．Zenzai モデルがあれば使う．DICTIONARY=<ディレクトリ> で辞書を差し替えられる．llama.cpp のログで結果が埋もれるので，実行時の標準エラーは捨てる
evaluate:
	@test -f "$(EVALUATION_DIR)/ajimee.tsv" || { echo "評価用のデータがありません: $(EVALUATION_DIR)/ajimee.tsv．make fetch-evaluation で取得してください" >&2; exit 1; }
	swift build --package-path core -c release --product hajime-playground
	@options=; if [ -f "$(ZENZAI_MODEL)" ]; then options="--zenzai $(abspath $(ZENZAI_MODEL))"; fi; \
	if [ -n "$(DICTIONARY)" ]; then options="$$options --dictionary $(abspath $(DICTIONARY))"; fi; \
	bin=$$(swift build --package-path core -c release --show-bin-path); \
	for file in core/Evaluation/conversion-basic.tsv core/Evaluation/conversion-everyday.tsv "$(EVALUATION_DIR)/ajimee.tsv" "$(EVALUATION_DIR)/tatoeba.tsv" core/Evaluation/vocabulary-*.tsv; do \
		[ -f "$$file" ] || { echo "== $$file がありません(make fetch-evaluation で取得)"; continue; }; \
		echo "== $$file"; \
		"$$bin/hajime-playground" --evaluate "$$file" $$options 2>/dev/null | tail -1; \
	done

# 前のリリース(BASE=タグ．既定はいちばん新しい v*)と今の作業ツリーの版で，かな漢字変換の指標を測って比べ，build/release-metrics/report.md に書く．
# リリースの PR に CI(.github/workflows/metrics.yml)がコメントするものと同じ．前の版をはじめから作るので時間がかかる
release-metrics:
	EVALUATION_DIR="$(EVALUATION_DIR)" MODELS_DIR="$(MODELS_DIR)" tools/evaluation/release_metrics.sh "$(BASE)" build/release-metrics

# 期待する文に着くまでの操作(↓ ← → ⇧← ⇧→)の数と，着いた割合を，文(conversion-basic と AJIMEE-Bench)で測る(R-25)．
# 候補の出し方ごとに，同梱の辞書と Zenzai モデルで測る．PRESENTATION=automatic,segmentList,list で出し方を選べる．
# ZENZAI_MODEL に xsmall のモデルを渡すときは ZENZAI_VARIANT=xsmall も付ける
PRESENTATION ?= automatic,segmentList,list
ZENZAI_VARIANT ?= small
evaluate-operations:
	@test -f "$(EVALUATION_DIR)/ajimee.tsv" || { echo "評価用のデータがありません: $(EVALUATION_DIR)/ajimee.tsv．make fetch-evaluation で取得してください" >&2; exit 1; }
	swift build --package-path core -c release --product hajime-playground
	@options="--presentation $(PRESENTATION)"; if [ -f "$(ZENZAI_MODEL)" ]; then options="$$options --zenzai $(abspath $(ZENZAI_MODEL)) --zenzai-variant $(ZENZAI_VARIANT)"; fi; \
	dictionary=$${DICTIONARY:-$(BUNDLED_DICTIONARY)}; if [ -d "$$dictionary" ]; then options="$$options --dictionary $$(cd "$$dictionary" && pwd)"; fi; \
	bin=$$(swift build --package-path core -c release --show-bin-path); \
	for file in core/Evaluation/conversion-basic.tsv "$(EVALUATION_DIR)/ajimee.tsv"; do \
		echo "== $$file"; \
		"$$bin/hajime-playground" --evaluate-operations "$$file" $$options 2>/dev/null | grep -E '^(==|第 1 候補)'; \
	done

# 変換エンジンどうしの相補性(単独の正解率・どれかが正解した割合・食い違う割合)と，検証木で候補を並べ替えた効果を，
# AJIMEE-Bench と語彙で測る(docs/dev/adr/0016-reading-aligned-fusion.md)．Hajime IME の 3 つの構成(ラティスだけ・Zenzai small・xsmall)の候補を
# $(EVALUATION_DIR)/engines/ に書き出す．ほかのエンジンの結果を同じ形(<セット>.<名前>.jsonl)でそこに置くと，相補性の表に加わる
ZENZAI_FAST_MODEL ?= $(MODELS_DIR)/zenz-v3.2-xsmall-Q5_K_M.gguf
evaluate-engines:
	@test -f "$(EVALUATION_DIR)/ajimee.tsv" || { echo "評価用のデータがありません: $(EVALUATION_DIR)/ajimee.tsv．make fetch-evaluation で取得してください" >&2; exit 1; }
	@test -f "$(ZENZAI_MODEL)" || { echo "Zenzai モデルがありません: $(ZENZAI_MODEL)．make fetch-models で取得してください" >&2; exit 1; }
	swift build --package-path core -c release --product hajime-playground
	@out="$(EVALUATION_DIR)/engines"; mkdir -p "$$out"; \
	dictionary=$${DICTIONARY:-$(BUNDLED_DICTIONARY)}; options=; if [ -d "$$dictionary" ]; then options="--dictionary $$(cd "$$dictionary" && pwd)"; fi; \
	bin=$$(swift build --package-path core -c release --show-bin-path); \
	for set in ajimee:$(EVALUATION_DIR)/ajimee.tsv vocab-person:core/Evaluation/vocabulary-person.tsv vocab-place:core/Evaluation/vocabulary-place.tsv vocab-other:core/Evaluation/vocabulary-other.tsv; do \
		name=$${set%%:*}; file=$${set#*:}; \
		"$$bin/hajime-playground" --dump-candidates "$$file" $$options 2>/dev/null | grep '^{' >| "$$out/$$name.lattice.jsonl"; \
		"$$bin/hajime-playground" --dump-candidates "$$file" --score $$options --zenzai "$(abspath $(ZENZAI_MODEL))" 2>/dev/null | grep '^{' >| "$$out/$$name.small.jsonl"; \
		if [ -f "$(ZENZAI_FAST_MODEL)" ]; then "$$bin/hajime-playground" --dump-candidates "$$file" $$options --zenzai "$(abspath $(ZENZAI_FAST_MODEL))" --zenzai-variant xsmall 2>/dev/null | grep '^{' >| "$$out/$$name.xsmall.jsonl"; fi; \
		echo "== $$name: 検証木で並べ替えた効果"; \
		$(PYTHON) tools/evaluation/reranking.py "$$file" "$$out/$$name.small.jsonl"; \
		echo "== $$name: エンジンどうしの相補性"; \
		engines=$$(for result in "$$out/$$name".*.jsonl; do engine=$${result##*/$$name.}; echo "$${engine%.jsonl}=$$result"; done); \
		$(PYTHON) tools/evaluation/complementarity.py "$$file" $$engines --baseline small --nfkc; \
	done

tokens:
	$(PYTHON) tools/tokens/check_contrast.py
	$(PYTHON) tools/tokens/generate_swift.py
	$(PYTHON) tools/tokens/generate_rust.py

# 初期設定ウィザードの文と場面(design/onboarding/pages.json)を検査し，Swift のソースに入れる．場面を変えたら，コマの正解も作り直す
onboarding:
	$(PYTHON) tools/onboarding/generate.py
	cd apps/windows && HAJIME_WRITE_ONBOARDING_FRAMES=1 cargo test --locked -p settings --lib onboarding

# 初期設定ウィザードの見本を，本物のエンジン(製品と同じ組み立て・AI・同梱の辞書．学習は空)の結果と比べる．
# onboarding-scenes は候補の中身を pages.json に書き込む．Release の hajime-playground と，make fetch-models で取るモデルが要る
ONBOARDING_BUILD ?= $(CURDIR)/build/onboarding
PLAYGROUND ?= $(CURDIR)/core/.build/release/hajime-playground

onboarding-scenes: ONBOARDING_COMMAND = write
check-onboarding-scenes: ONBOARDING_COMMAND = check
onboarding-scenes check-onboarding-scenes:
	@mkdir -p "$(ONBOARDING_BUILD)"
	$(PYTHON) tools/onboarding/scenes.py script "$(ONBOARDING_BUILD)/script.json"
	LLAMA_DIR="$(abspath $(LLAMA_DIR))" $(PYTHON) tools/onboarding/replay.py "$(ONBOARDING_BUILD)/script.json" "$(ONBOARDING_BUILD)/result.txt" "$(PLAYGROUND)" \
		--zenzai "$(abspath $(ZENZAI_MODEL))" --zenzai-fast "$(abspath $(ZENZAI_FAST_MODEL))" --jinen "$(abspath $(JINEN_MODEL))" --dictionary "$(abspath $(BUNDLED_DICTIONARY))" \
		--search-tables "$(MODELS_DIR)/hajime-search-tables"
	$(PYTHON) tools/onboarding/scenes.py $(ONBOARDING_COMMAND) "$(ONBOARDING_BUILD)/script.json" "$(ONBOARDING_BUILD)/result.txt"

protocol:
	$(PYTHON) tools/protocol/generate.py

# Windows の設定の画面が読む，設定の項目の名前と範囲の写し(protocol/settings-catalog.json)を作り直す
settings-catalog:
	HAJIME_WRITE_SETTINGS_CATALOG=1 swift test --package-path core --filter SettingsCatalogTests
