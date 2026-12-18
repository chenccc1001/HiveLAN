"""一次重新生成 docs/assets/ 下的全部插图：python3 build.py"""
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
    wordmark.build()
    who_for.build()
    start_steps.build()
    chat_demo.build()
    footer.build()
    social.build()
