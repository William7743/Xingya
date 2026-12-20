import Foundation
import Darwin

@main
struct IntegrationTest {
    static func main() {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let model = base.appendingPathComponent("Contents/Resources/LocalLanguage/Qwen3-0.6B-Q4_0.gguf")
        let binary = base.appendingPathComponent("Contents/MacOS/XingyaLanguage")
        let wrongPath = base.appendingPathComponent("missing/Qwen3-0.6B-Q4_0.gguf")
        let bad = LocalLanguageWorker(workerURL: binary, modelURL: wrongPath)
        let good = LocalLanguageWorker(workerURL: binary, modelURL: model)
        func fail(_ result: String) -> Never {
            print("FAIL:", result)
            fflush(stdout)
            exit(1)
        }
        func ask(_ text: String, language: String, next: @escaping () -> Void) {
            var stream = ""
            good.ask(text, onToken: { stream += $0 }) { result in
                guard case .success(let reply) = result else { fail("\(language): \(result)") }
                guard !reply.text.isEmpty, stream == reply.text, reply.tokens <= 90,
                      reply.firstVisibleMS != nil else { fail("bad stream \(language)") }
                if language == "Chinese" {
                    guard reply.text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains(Int($0.value)) }) else {
                        fail("Chinese response missing Han characters")
                    }
                }
                if language == "English" {
                    guard reply.text.range(of: "[a-zA-Z]", options: .regularExpression) != nil else {
                        fail("English response missing Latin text")
                    }
                }
                print("\(language): \(reply.text) | first \(reply.firstVisibleMS!) ms, whole \(reply.durationMS) ms, \(reply.tokens) tokens")
                next()
            }
        }
        bad.start { outcome in
            guard case .failure(.unavailable) = outcome else { fail("missing model not rejected") }
            print("PASS missing model")
            good.warmup { outcome in
                guard case .success = outcome else { fail("warmup \(outcome)") }
                print("PASS warmup")
                ask("请用一句中文向我打招呼。", language: "Chinese") {
                    ask("Please greet me in one short English sentence.", language: "English") {
                        var cancelled = false
                        good.ask("Write a very long story about a robot exploring the woods, at least twenty paragraphs.",
                                 onToken: { _ in
                            if !cancelled {
                                cancelled = true
                                good.cancel()
                            }
                        }) { outcome in
                            guard cancelled, case .failure(.cancelled) = outcome else {
                                fail("active cancellation failed: \(outcome)")
                            }
                            print("PASS active cancellation")
                            good.warmup { outcome in
                                guard case .success = outcome else { fail("restart \(outcome)") }
                                print("PASS restart")
                                ask("Hello, Xingya! Say something kind.", language: "English") {
                                    good.close {
                                        print("PASS close and release")
                                        fflush(stdout)
                                        exit(0)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { fail("integration timeout") }
        dispatchMain()
    }
}
