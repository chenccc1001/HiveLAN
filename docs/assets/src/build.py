"""一次重新生成 docs/assets/ 下的全部插图：python3 build.py"""
import buttons
import chat_demo
import footer
import hive_story  # 导入时就算好了主动画
import social
import start_steps
import who_for
import wordmark

if __name__ == "__main__":
    (hive_story.ASSETS / "hive-story.svg").write_text(hive_story.svg, encoding="utf-8")
    print(f"hive-story.svg: {len(hive_story.svg.encode())} bytes")
    (hive_story.ASSETS / "hive-story-en.svg").write_text(hive_story.svg_en, encoding="utf-8")
    print(f"hive-story-en.svg: {len(hive_story.svg_en.encode())} bytes")
    wordmark.build()
    who_for.build()
    who_for.build_mobile()
    who_for.build("en")
    who_for.build_mobile("en")
    start_steps.build()
    start_steps.build_mobile()
    start_steps.build("en")
    start_steps.build_mobile("en")
    chat_demo.build()
    chat_demo.build_mobile()
    chat_demo.build_en()
    buttons.build()
    footer.build()
    social.build()
