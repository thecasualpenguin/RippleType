// Separate process so a malformed custom model cannot crash the UI.
// stdin: little-endian uint32 byte count then 16 kHz mono float32 audio.
// stdout: same framing, UTF-8. The first frame is the ready handshake.
#include <whisper.h>
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

static bool reply(const std::string &text) {
    uint32_t size = text.size();
    return fwrite(&size, sizeof size, 1, stdout) == 1 &&
           fwrite(text.data(), 1, size, stdout) == size && fflush(stdout) == 0;
}

int main(int argc, char **argv) {
    if (argc != 3) return 1;
    auto opts = whisper_context_default_params();
    auto *ctx = whisper_init_from_file_with_params(argv[1], opts);
    if (!ctx) return 2;
    if (!whisper_is_multilingual(ctx) && std::string(argv[2]) != "en") return 3;

    auto p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = 4;
    p.language = argv[2];
    p.translate = false;
    p.no_context = true;
    p.single_segment = true;
    p.no_timestamps = true;
    p.print_progress = p.print_realtime = p.print_timestamps = p.print_special = false;
    p.suppress_nst = true;
    p.greedy.best_of = 1;
    p.temperature_inc = 0;
    if (!reply("ready")) return 4;
    uint32_t size;
    while (fread(&size, sizeof size, 1, stdin) == 1) {
        if (!size || size % sizeof(float) || size > 16 * 16000 * sizeof(float)) return 5;
        std::vector<float> audio(size / sizeof(float));
        if (fread(audio.data(), 1, size, stdin) != size) return 6;
        // Whisper needs padding at the end of very short utterances.
        audio.resize(std::max<size_t>(audio.size() + 3200, 19200), 0.f);
        if (whisper_full(ctx, p, audio.data(), (int) audio.size()) != 0) return 7;
        std::string result;
        for (int i = 0; i < whisper_full_n_segments(ctx); ++i) {
            if (whisper_full_get_segment_no_speech_prob(ctx, i) < 0.85f)
                result += whisper_full_get_segment_text(ctx, i);
        }
        if (!reply(result)) break;
    }
    whisper_free(ctx);
}
