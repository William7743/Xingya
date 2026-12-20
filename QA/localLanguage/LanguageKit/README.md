# 星芽本地闲聊 LanguageKit

此处是独立可复制、可离线重建的工作进程与 Swift 包装。Qwen3-0.6B Q4_0 真实公开预训练模型在本机 Intel CPU 上生成文字。它适合显式选择的离线闲聊试验。实时感官、身体读数、动作控制、工具与执行结果必须由星芽现有确定性路径处理。

## 直接集成

将以下目录中的文件按同样相对结构复制到待构建 App 的 Contents 下，并把单独的 Swift 源文件加入 App 的 Swift 编译列表。当前已生成 Mach-O x86_64 可执行文件。Intel i7-1068NG7/macOS 26.2、Swift 5.8.1 编译运行通过。

```
LanguageKit/
  LocalLanguageWorker.swift
  Contents/
    MacOS/
      XingyaLanguage
    Resources/
      LocalLanguage/
        Qwen3-0.6B-Q4_0.gguf
        Qwen3-LICENSE
        llama.cpp-LICENSE
        nlohmann-json-LICENSE
        SOURCES.txt
  vendor/llama-b6000.tar.gz
  Worker.cpp
  CMakeLists.txt
  rebuild.sh
  SHA256SUMS
  test.sh
```

权重 428,970,080 B，可执行文件约3.3 MB。唯一模型为 Qwen3-0.6B Q4_0（Apache-2.0），所带引擎及 JSON 解析（MIT）均保留原始许可和来源。模型与引擎原归档 SHA256 固定于 SHA256SUMS，源归档未改。详情见 SOURCES.txt。

```swift
let language = LocalLanguageWorker(threads: 2)
language.warmup { result in
    // ready means the model and fixed-system prefix have been prefilled
}
language.ask("你好，星芽！", history: [], onToken: { fragment in
    // Append fragment to the current UI message if this is still its active turn.
}, completion: { result in
    switch result {
    case .success(let reply):
        // reply.text, reply.firstVisibleMS, reply.durationMS,
        // reply.tokens, reply.truncated
        break
    case .failure(let error):
        // Show a local failure or use the normal explicitly selected fallback.
        print(error.localizedDescription)
    }
})
// A user interruption or change of language mode:
language.cancel()
// When leaving the local mode, release CPU worker + weights and KV:
language.close()
```

- `start(completion:)` 与 `warmup(completion:)` 等价。
- `ask(_:history:onToken:completion:)` 仅一个在途请求。函数会自动启动 worker，已启动则直接生成。回调均在主队列；`Reply` 是拼接完的文字、首字和总时延、生成 token 数、截断标志。历史可传 `[LocalLanguageWorker.Message(role: .user, text: "..."), .init(role: .assistant, text: "...")]`，最多3对。主程序另持历史，不在 worker 端存档。
- `cancel()` 异步取消当次工作、关闭子进程并等待退出，下一次 ask 或 warmup 可重新加载。被取消请求完成回调返回 .cancelled，尚未投递的 token 回调被屏蔽。App 应在模式切换/打断时也更新自己的 UI turn id，忽略已经显示或已经投递到 UI 的旧回调。
- `close(completion:)`（completion默认可省略）释放子进程、管道及内存，回调表示已完成清理。可再次 start。没有为模型开服务端口。
- 默认从 Bundle.main 的 Contents 路径寻找资源。另有仅供可信代码和测试使用的 `init(workerURL:modelURL:threads:)`。资源名和权重体积需匹配，通过 rebuild.sh 核验 SHA256；App 打包流程应再次核对资源校验并签名。

初始界面可立即响应“收到/思考中”；本机双线程实际 warm 首字约0.15–0.4秒，复杂 prompt 或模型重新加载更久。真实 100ms 首字未达。不要让该工作进程的文字直接触发动作，不能从输出解析工具或命令。用户明确选择离线时，应清楚展示它的能力范围，保留用户取消、静默及已有话轮门禁，UI 异步消费可见文字。已验证动作和真实设备状态回答走原有权威控制模块。

## 本机协议与边界

工作进程启参为固定 Qwen3 GGUF 路径，1或2个 CPU 线程。启动预填一个固定、无个人数据、无模拟读数的中文系统 prompt。使用 Qwen3 空思考前缀；只沿用固定 system KV，生成时用外部提供的临时历史，逐轮移除 user 和 assistant KV 位置。因 KV 的已分配缓冲本身可能保留旧中间值直到重用或进程退出，取消/关闭会终止进程释放全部内存。没有磁盘会话和模型训练写入。

stdin 每行一个UTF-8 JSON，大小上限16,384字节。如：

```json
{"id":"turn-1","text":"陪我聊聊今天的天气想象吧。","history":[]}
```

可省略 history；其每条是 `{"role":"user","text":"..."}` 或 assistant，必须完整成对。用户文字最长2048 UTF-8 字节，历史每条1024字节，768 token 上下文总限，生成上限严格90 token。无 system 输入、无可调用文件/路径/工具字段。普通消息 token 化不把伪造的角色标记解释成实际提示边界。

stdout 为以下 JSONL 事件。UTF-8 token 片段用 hex，避免一个中文字符跨多个 BPE token 时被 JSON 序列化破坏；Swift 包装自动增量拼接。

```json
{"event":"ready","ms":1240.0,"maxTokens":90}
{"event":"token","id":"turn-1","ms":186.0,"hex":"e4bda0"}
{"event":"done","id":"turn-1","ms":600.0,"tokens":12,"stop":"eog"}
{"event":"error","id":"turn-1","reason":"invalid_or_too_long"}
```

示例毫秒数为协议说明。实际计时见 integration-result.txt。stop 可为 eog / limit / control / decode_error / piece_error；Swift 对非 eog/limit 视为失败并释放工作进程。JSONL 是纯文本推断协议，模型输出不被执行。进程加载固定已验收字节数的 GGUF，静态 CPU C API 无工具库、CLI 或服务器。Swift 只用 /usr/bin/nice -n 15 和 /usr/bin/sandbox-exec 启动已知二进制，若 sandbox 或模型不可用则失败，无无沙箱后备。sandbox 拒绝网络、写入所有文件、执行其他进程，并禁止 HOME 中除了指定 worker、所选权重以外的文件数据读取。系统库读权限留给 macOS 加载器，模型没有任意文件读取入口。该 profile 并非通用第三方不可信程序的完全系统文件隔离器。

## 离线重建和测试

CMake、clang++、Swift 编译器需已安装。本包内已有已校验的原版源码归档和 GGUF，重建不联网，不装全局包。AppleClang 14 在 Ice Lake native 模式出过编译器错误，CMake 显式 AVX2/FMA/F16C/BMI2；无 Metal/GPU、OpenMP、BLAS、Accelerate、RPC、curl、server、tools。

```sh
./rebuild.sh
./test.sh
```

`test.sh` 包含真机语言推断与 Swift 包装、沙盒权限独立检查。通过后可只复制 Contents 中的资源和 Swift 源，保留重建归档用于未来复现。测试只使用离线合成短问句和 QA 生成的文件：

- 缺失固定模型时拒绝启动；正常 warmup 成功。
- 中文实答 “你好！有什么可以帮忙的吗？” 首字258ms，总616ms（8 token）；英文 “Hello! 😊” 首字204ms，总326ms（4 token）。
- 在生成长故事第一个可见片段时取消，成功回调 .cancelled；下一轮重新 warmup 后英文答复首字289ms，总590ms（9 token）；close 等待退出释放内存。
- 沙盒实际准许指定模拟模型文件读取，拒绝读取 HOME 内另一个合成文件、创建文件及执行另一无害程序。探针只用于 QA，不包含于交付 Contents，未测试网络连接以保持全离线。
- 全部可复现记录见 integration-result.txt、permission-result.txt、rebuild.log。

完整两候选对照、缓存及未见提示的实测见 [上一级 QA 报告](../README.md)。Qwen3 0.6B 全量基准20条10通过、2部分、8失败；Qwen2.5 更慢且也有严重语义错误。微型 Qwen3 即使在系统提示禁止访问感官/外部操作时仍可能言语虚构，复杂多轮和事实问答也会失败。因此本包只是显式低风险离线聊天的实验能力，语言生成不得作为设备授权或事实来源；后续 App UI 的所有真实状态、动作及实时反馈须保持既有独立控制。语言模型本身未从仿生95脑区活动训练而来。
