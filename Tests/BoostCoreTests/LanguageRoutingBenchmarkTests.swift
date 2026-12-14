import XCTest
@testable import BoostCore

/// VOASSIST_ROUTING_BENCH=1 swift test -c release --filter LanguageRoutingBenchmarkTests
final class LanguageRoutingBenchmarkTests: XCTestCase {
    func testComparePlanningCost() throws {
        guard ProcessInfo.processInfo.environment["VOASSIST_ROUTING_BENCH"] == "1" else { throw XCTSkip("按需运行性能对比") }
        let scheme = VoiceScheme.defaultTingting
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(scheme)) as? [String: Any])
        object["third"] = ["id": "com.apple.voice.compact.ja-JP.Kyoko", "name": "Kyoko", "lang": "ja-JP"]
        // 旧版忽略未知字段，新版读出第三语音；两份源码使用相同输入。
        let triple = try JSONDecoder().decode(VoiceScheme.self, from: JSONSerialization.data(withJSONObject: object))
        let rules = RuleBook([])
        // 不重复的自然文本用于防止重复段落让缓存收益显得过高。
        let varied = """
        清晨的车站已经热闹起来，旅客提着行李走向检票口。Please keep your ticket ready before boarding.
        窗外的雨渐渐停了，远处的山被薄雾遮住。The train will depart from the eastern platform shortly.
        今日は図書館で新しい本を借りました。Remember to return borrowed items before the due date.
        工作人员正在检查设备，同时提醒大家保管好自己的物品。Your personal belongings should remain with you at all times.
        昼休みに友達と近くの公園を散歩しました。Fresh air and a short walk can make the afternoon more pleasant.
        会议结束以后，我们把讨论结果整理成文档，准备发送给其他同事。We will review the proposed changes during the next meeting.
        明日の朝は少し早く家を出る予定です。Please allow extra travel time because the road may be busy.
        新的展览介绍了这座城市的历史，包括建筑、交通和日常生活的变化。Visitors can explore the collection at their own pace.
        美術館の入り口で地図を受け取りました。The information desk can help you find the gallery you are looking for.
        晚饭后大家坐在窗边聊天，商量周末去哪里游玩。A quiet evening is a good opportunity to make plans together.
        """
        let samples = [
            ("中文短句", "打开设置"),
            ("英文短词", "Hello"),
            ("品牌名", "Safari"),
            ("单个字母", "C"),
            ("中英混合", "请打开 Finder 窗口，输入编号 1234，然后按 Return 确认。"),
            ("中英日混合", "请打开 Finder 窗口。Hello, this is a voice test. 今日は晴れです。番号は5678です。"),
            ("三语方案长句", "请打开 Finder 窗口。Hello, this is a voice test. 今日は晴れです。番号は5678です。"),
            ("纯英文", "Open Finder and enter 1234, then press Return."),
            ("纯标点", "。，！？"),
            ("不重复多语长文", varied),
            ("混合长文约500字", String(repeating: "请打开 Finder 窗口，输入编号 1234。Hello everyone. 今日は晴れです。", count: 10)),
            ("混合长文约2500字", String(repeating: "请打开 Finder 窗口，输入编号 1234。Hello everyone. 今日は晴れです。", count: 50))
        ]
        func timed<T>(_ action: () -> T) -> (Double, T) {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = action()
            return (Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000, value)
        }
        for (label, text) in samples {
            let scheme = label == "三语方案长句" ? triple : scheme
            let ssml = "<speak>\(text)</speak>"
            let (first, plan) = timed { ApplePlanner.plan(ssml, scheme: scheme, rules: rules, map: .measured) }
            var splitting: [Double] = [], planning: [Double] = []
            let iterations = text.count > 200 ? 50 : 500
            for _ in 0..<iterations {
                let (split, runs) = timed { BoostSynthesis.pieces(text, scheme: scheme, rules: rules) }
                XCTAssertFalse(runs.isEmpty && text != "。，！？")
                splitting.append(split)
                let (elapsed, p) = timed { ApplePlanner.plan(ssml, scheme: scheme, rules: rules, map: .measured) }
                XCTAssertFalse(p.pieces.isEmpty)
                planning.append(elapsed)
            }
            splitting.sort(); planning.sort()
            print(String(format: "BENCH %@ first=%.3f split_p50=%.3f split_p95=%.3f plan_p50=%.3f plan_p95=%.3f pieces=%d", label, first, splitting[iterations / 2], splitting[iterations * 95 / 100], planning[iterations / 2], planning[iterations * 95 / 100], plan.pieces.count))
        }
    }
}
