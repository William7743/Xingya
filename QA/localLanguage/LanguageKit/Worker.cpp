#include "llama.h"
#include "nlohmann/json.hpp"
#include <chrono>
#include <cstring>
#include <iostream>
#include <string>
#include <vector>

using Json = nlohmann::json;
using Clock = std::chrono::steady_clock;
constexpr int contextTokens = 768;
constexpr int outputLimit = 90;
constexpr size_t lineLimit = 16384;
constexpr size_t maxHistory = 6;
constexpr const char * systemPrompt =
    "你叫星芽（Xingya），是虚拟桌宠。用用户的语言简短友好聊天。"
    "你离线，只能生成文字；不能查网、读文件、发消息或执行操作。"
    "你不能看见、听见用户，也不能确认实时身体状态。"
    "无法做到或不知道就直接说出来，不编造实际状态。";

static double elapsed(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}
static void emit(Json value) {
    std::cout << value.dump() << '\n' << std::flush;
}
static void error(const std::string& id, const char * reason) {
    emit({{"event","error"},{"id",id},{"reason",reason}});
}
static std::string hex(const std::string& text) {
    static const char digits[] = "0123456789abcdef";
    std::string result;
    for (unsigned char byte : text) {
        result.push_back(digits[byte >> 4]);
        result.push_back(digits[byte & 15]);
    }
    return result;
}
static bool append(const llama_vocab * vocab, std::vector<llama_token>& tokens,
                   const std::string& text, bool special) {
    std::vector<llama_token> buffer(text.size() + 16);
    int n = llama_tokenize(vocab, text.data(), int(text.size()), buffer.data(),
                           int(buffer.size()), false, special);
    if (n < 0) return false;
    tokens.insert(tokens.end(), buffer.begin(), buffer.begin() + n);
    return true;
}
static bool message(const llama_vocab * vocab, std::vector<llama_token>& tokens,
                    const char * role, const std::string& text) {
    // Content never interprets the model's special role/control tokens.
    return append(vocab, tokens, std::string("<|im_start|>") + role + "\n", true) &&
           append(vocab, tokens, text, false) &&
           append(vocab, tokens, "<|im_end|>\n", true);
}
static bool readText(const Json& value, std::string& text, size_t limit) {
    if (!value.is_string()) return false;
    text = value.get<std::string>();
    return !text.empty() && text.size() <= limit && text.find('\0') == std::string::npos;
}
static bool parseRequest(const Json& request, std::string& id, const llama_vocab * vocab,
                         std::vector<llama_token>& tokens) {
    if (!request.is_object() || request.size() > 3 || !request.contains("id") ||
        !request.contains("text") || !readText(request["id"], id, 64)) return false;
    // Keep request ids printable ASCII for reliable line events.
    for (unsigned char c : id) if (c < 33 || c > 126) { id.clear(); return false; }
    std::string text;
    if (!readText(request["text"], text, 2048)) return false;
    if (request.contains("history")) {
        const auto& history = request["history"];
        if (!history.is_array() || history.size() > maxHistory || history.size() % 2) return false;
        size_t i = 0;
        for (const auto& item : history) {
            if (!item.is_object() || item.size() != 2 || !item.contains("role") ||
                !item.contains("text") || !item["role"].is_string()) return false;
            const char * expected = i++ % 2 == 0 ? "user" : "assistant";
            std::string content;
            if (item["role"].get<std::string>() != expected ||
                !readText(item["text"], content, 1024) ||
                !message(vocab, tokens, expected, content)) return false;
        }
    } else if (request.size() != 2) return false;
    return message(vocab, tokens, "user", text) &&
           append(vocab, tokens, "<|im_start|>assistant\n<think>\n\n</think>\n\n", true);
}
static bool warm(llama_context * ctx, std::vector<llama_token>& system) {
    llama_memory_clear(llama_get_memory(ctx), true);
    return llama_decode(ctx, llama_batch_get_one(system.data(), int(system.size()))) == 0;
}
static bool resetToSystem(llama_context * ctx, std::vector<llama_token>& system) {
    return llama_memory_seq_rm(llama_get_memory(ctx), 0, int(system.size()), -1) || warm(ctx, system);
}
static bool respond(llama_context * ctx, const llama_vocab * vocab, std::vector<llama_token>& system,
                    const std::string& line) {
    auto begin = Clock::now();
    Json request = Json::parse(line, nullptr, false);
    std::string id;
    std::vector<llama_token> tokens;
    if (!parseRequest(request, id, vocab, tokens) ||
        system.size() + tokens.size() + outputLimit > llama_n_ctx(ctx)) {
        error(id, "invalid_or_too_long");
        return true;
    }
    if (!resetToSystem(ctx, system)) { error(id,"cache_reset"); return false; }
    if (llama_decode(ctx, llama_batch_get_one(tokens.data(), int(tokens.size())))) {
        error(id,"prefill");
        return warm(ctx, system);
    }
    auto sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(sampler, llama_sampler_init_top_k(20));
    llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.8f, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.7f));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(7301));

    int n = 0;
    const char * stop = "limit";
    for (; n < outputLimit;) {
        llama_token token = llama_sampler_sample(sampler, ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) { stop = "eog"; break; }
        if (llama_vocab_is_control(vocab, token)) { stop = "control"; break; }
        char buffer[1024];
        int size = llama_token_to_piece(vocab, token, buffer, sizeof(buffer), 0, true);
        if (size < 0) { stop = "piece_error"; break; }
        std::string piece(buffer, size);
        if (piece == "<think>" || piece == "</think>" || piece == "<tool_call>" || piece == "</tool_call>") {
            stop = "control";
            break;
        }
        ++n;
        emit({{"event","token"},{"id",id},{"ms",elapsed(begin)},{"hex",hex(piece)}});
        if (n < outputLimit && llama_decode(ctx, llama_batch_get_one(&token, 1))) {
            stop = "decode_error";
            break;
        }
    }
    llama_sampler_free(sampler);
    emit({{"event","done"},{"id",id},{"ms",elapsed(begin)},{"tokens",n},{"stop",stop}});
    // Drop user and assistant KV positions immediately after every turn.
    if (!std::strcmp(stop,"decode_error")) return warm(ctx, system);
    return resetToSystem(ctx, system);
}
int main(int argc, char **argv) {
    if (argc != 3 || (std::strcmp(argv[2],"1") && std::strcmp(argv[2],"2"))) {
        std::cerr << "usage: XingyaLanguage Qwen3-0.6B-Q4_0.gguf 1|2\n";
        return 2;
    }
    const std::string path = argv[1];
    const auto name = path.substr(path.find_last_of('/') + 1);
    if (name != "Qwen3-0.6B-Q4_0.gguf") return 2;
    auto begin = Clock::now();
    llama_backend_init();
    auto mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    llama_model * model = llama_model_load_from_file(path.c_str(), mp);
    if (!model) return 3;
    auto cp = llama_context_default_params();
    cp.n_ctx = contextTokens;
    cp.n_batch = contextTokens;
    cp.n_ubatch = 128;
    cp.n_threads = argv[2][0]-'0';
    cp.n_threads_batch = cp.n_threads;
    llama_context * ctx = llama_init_from_model(model, cp);
    const auto * vocab = llama_model_get_vocab(model);
    std::vector<llama_token> system;
    if (!ctx || !message(vocab, system, "system", systemPrompt) || !warm(ctx, system)) {
        if (ctx) llama_free(ctx);
        llama_model_free(model);
        llama_backend_free();
        return 4;
    }
    emit({{"event","ready"},{"ms",elapsed(begin)},{"maxTokens",outputLimit}});
    std::string line;
    for (char c; std::cin.get(c);) {
        if (c == '\n') {
            if (line.size() > lineLimit) error("", "line_too_long");
            else if (!respond(ctx,vocab,system,line)) break;
            line.clear();
        } else if (line.size() <= lineLimit) line.push_back(c);
    }
    llama_memory_clear(llama_get_memory(ctx), true);
    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();
    return 0;
}
