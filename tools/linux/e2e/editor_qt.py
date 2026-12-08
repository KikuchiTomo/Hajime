#!/usr/bin/env python3
"""通しの試験に使う Qt の入力欄(editor.py の Qt 版)．打たれた文字(確定した文字)を，変わるたびにファイルに書く．

使い方: editor_qt.py <書き出し先のファイル>
"""
import sys

from PyQt6.QtWidgets import QApplication, QPlainTextEdit

output = sys.argv[1]
application = QApplication(sys.argv)
view = QPlainTextEdit()
view.setWindowTitle("hajime-e2e")
view.resize(640, 240)


def changed():
    with open(output, "w", encoding="utf-8") as file:
        file.write(view.toPlainText())


view.textChanged.connect(changed)
view.show()
view.setFocus()
sys.exit(application.exec())
