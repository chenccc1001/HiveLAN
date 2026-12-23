"""一次重新生成 docs/assets/ 下的全部插图：python3 build.py"""
import buttons
import chat_demo
import footer
import hive_story  # 导入时就算好了主动画
import how_it_works
import social
import start_steps
import who_for
import wordmark

if __name__ == "__main__":
    (hive_story.ASSETS / "hive-story.svg").write_text(hive_story.svg, encoding="utf-8")
    print(f"hive-story.svg: {len(hive_story.svg.encode())} bytes")
    (hive_story.ASSETS / "hive-story-en.svg").write_text(hive_story.svg_en, encoding="utf-8")
    print(f"hive-story-en.svg: {len(hive_story.svg_en.encode())} bytes")
    for n, t in (("hive-story-dark.svg", hive_story.svg_dark), ("hive-story-en-dark.svg", hive_story.svg_en_dark)):
        (hive_story.ASSETS / n).write_text(t, encoding="utf-8")
        print(f"{n}: {len(t.encode())} bytes")
    wordmark.build()
    who_for.build_all()       # 浅色 + 深色
    start_steps.build_all()   # 浅色 + 深色
    chat_demo.build_all()     # 浅色 + 深色
    how_it_works.build_all()  # 浅色 + 深色
    buttons.build()
    footer.build()
    social.build()
