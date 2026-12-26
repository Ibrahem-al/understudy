// The helper that runs the speech models. It lives as long as one call.
//
//   VoiceEngine --people <model file>    who is talking (Nemotron 3 Diarization). Every request goes on where the last one stopped.
//                                        Reply: "T" and the ms of audio judged so far, then one line per stretch of speech in the
//                                        last minute (start ms, end ms, person). People keep their number for the whole call.
//   VoiceEngine --second <model file>    Cohere Transcribe 2.0. Requests and replies as for Parakeet below, but without the lines for the words.
//
// The speech model (NVIDIA Parakeet, through transcribe.cpp on the GPU), in a process of its own that lives only as
// long as one dictation. The model and the GPU driver need 100–200 MB while they work and never give all of it back;
// when the process ends, macOS takes back everything. The model file stays in macOS's file cache, so the next start is
// quick.
//
//   VoiceEngine <model file>
//
// Gets ready at once, then answers requests on standard input until it closes:
//   request: UInt32 number of samples, then that many Float32 samples (mono, 16 kHz)
//   reply:   UInt32 number of bytes, then that many bytes of UTF-8: "T" and the text on the first line, then one line
//            per word (start ms, end ms, word, separated by tabs). Or "E" and what went wrong; then it exits.

#include "transcribe.h"
#include "transcribe/diarize.h"
#include "transcribe/nemotron3_diar.h"

#include <cerrno>
#include <cstdint>
#include <cstdlib>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <string>
#include <unistd.h>
#include <vector>

namespace {

/// Where the replies go: a copy of standard output, which itself is closed off so that nothing else can write there.
int out_fd = -1;

/// False at the end of the input.
bool read_all(void * to, size_t size) {
    for (size_t done = 0; done < size;) {
        const ssize_t n = read(STDIN_FILENO, static_cast<char *>(to) + done, size - done);
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n <= 0) {
            return false;
        }
        done += static_cast<size_t>(n);
    }
    return true;
}

void reply(const std::string & body) {
    const uint32_t size = static_cast<uint32_t>(body.size());
    std::string    out(reinterpret_cast<const char *>(&size), sizeof size);
    out += body;
    for (size_t done = 0; done < out.size();) {
        const ssize_t n = write(out_fd, out.data() + done, out.size() - done);
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n <= 0) {
            _exit(1);  // nobody is listening anymore
        }
        done += static_cast<size_t>(n);
    }
}

void check(transcribe_status status, const char * step) {
    if (status != TRANSCRIBE_OK) {
        const char * reason = transcribe_status_string(static_cast<int>(status));
        reply(std::string("EThe speech model couldn’t ") + step + ": " + (reason ? reason : "unknown error"));
        _exit(1);
    }
}

std::string transcribe(transcribe_model * model, std::vector<float> & samples, bool second) {
    // It closes the last sentence more reliably when some silence follows.
    samples.resize(samples.size() + 9600, 0.0f);

    transcribe_session_params params;
    transcribe_session_params_init(&params);
    // What runs on the CPU is a chain of tiny steps: more threads mostly wait for each other, using 2–4 times as much
    // CPU for the same speed.
    params.n_threads = 1;
    transcribe_session * session = nullptr;
    check(transcribe_session_init(model, &params, &session), "start");

    transcribe_run_params run;
    transcribe_run_params_init(&run);
    run.timestamps = second ? TRANSCRIBE_TIMESTAMPS_NONE : TRANSCRIBE_TIMESTAMPS_WORD;
    if (second) {
        run.language = "en";  // the voice is for English
    }
    check(transcribe_run(session, samples.data(), static_cast<int>(samples.size()), &run), "transcribe");

    const char * text = transcribe_full_text(session);
    std::string  out  = "T";
    for (const char * c = text ? text : ""; *c; c++) {
        out += *c == '\n' ? ' ' : *c;
    }
    out += '\n';
    for (int i = 0; i < transcribe_n_words(session); i++) {
        transcribe_word word;
        transcribe_word_init(&word);
        if (transcribe_get_word(session, i, &word) == TRANSCRIBE_OK && word.text) {
            out += std::to_string(word.t0_ms) + '\t' + std::to_string(word.t1_ms) + '\t' + word.text + '\n';
        }
    }
    transcribe_session_free(session);
    return out;
}

/// Who is talking, live. About a third of a second behind.
struct people {
    transcribe_diarize_session * session = nullptr;

    void begin(transcribe_model * model) {
        check(transcribe_diarize_session_init(model, nullptr, &session), "start");
        transcribe_nemotron3_diar_diarize_ext ext;
        transcribe_nemotron3_diar_diarize_ext_init(&ext);
        ext.preset = TRANSCRIBE_NEMOTRON3_DIAR_PRESET_ULTRA_LOW_LATENCY;
        transcribe_diarize_params params;
        transcribe_diarize_params_init(&params);
        params.family = &ext.ext;
        check(transcribe_diarize_stream_begin(session, &params), "start");
    }

    std::string feed(const std::vector<float> & samples) {
        check(transcribe_diarize_stream_feed(session, samples.data(), static_cast<int>(samples.size())), "tell voices apart");
        transcribe_diarize_result result;
        transcribe_diarize_result_init(&result);
        check(transcribe_diarize_get_result(session, &result), "tell voices apart");
        std::string out = "T" + std::to_string(result.processed_ms) + '\n';
        for (int i = 0; i < result.n_segments; i++) {
            transcribe_speaker_segment part;
            transcribe_speaker_segment_init(&part);
            if (transcribe_diarize_get_segment(session, i, &part) == TRANSCRIBE_OK && part.t1_ms > result.processed_ms - 60000) {
                out += std::to_string(part.t0_ms) + '\t' + std::to_string(part.t1_ms) + '\t' + std::to_string(part.speaker_id) + '\n';
            }
        }
        return out;
    }
};

}  // namespace

int main(int argc, char ** argv) {
    const std::string mode = argc == 3 ? argv[1] : "";
    if (argc != 2 && mode != "--people" && mode != "--second") {
        return 2;
    }
    out_fd = dup(STDOUT_FILENO);
    if (out_fd < 0 || dup2(STDERR_FILENO, STDOUT_FILENO) < 0) {
        return 2;
    }
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    // When the call's process dies, this one goes too, also in the middle of loading.
    const pid_t       call = getppid();
    dispatch_source_t gone = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, call, DISPATCH_PROC_EXIT, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_event_handler_f(gone, [](void *) { _exit(1); });
    dispatch_resume(gone);
    if (getppid() != call) {
        _exit(1);
    }
    // With ggml's residency sets on, a thread would wake 200 times a second and keep the whole model wired in memory.
    setenv("GGML_METAL_NO_RESIDENCY", "1", 1);
    // Without a handler the library writes to stderr.
    transcribe_log_set([](transcribe_log_level, const char *, void *) {}, nullptr);

    transcribe_model_load_params load;
    transcribe_model_load_params_init(&load);
    // Never the CPU: it would copy 290 MB of weights. Without Metal this fails and the app uses Apple's engine.
    load.backend = TRANSCRIBE_BACKEND_METAL;
    load.no_mmap = false;
    transcribe_model * model = nullptr;
    check(transcribe_model_load_file(argv[argc - 1], &load, &model), "load");

    // A second of silence reads the model from disk and prepares the GPU, all while the user is still talking.
    std::vector<float> samples(16000, 0.0f);
    people             room;
    if (mode == "--people") {
        room.begin(model);
    } else {
        transcribe(model, samples, mode == "--second");
    }

    uint32_t count = 0;
    while (read_all(&count, sizeof count)) {
        if (count > 16000 * 600) {
            _exit(2);
        }
        samples.assign(count, 0.0f);
        if (!read_all(samples.data(), count * sizeof(float))) {
            break;
        }
        reply(mode == "--people" ? room.feed(samples) : transcribe(model, samples, mode == "--second"));
    }
    // Skips freeing the model piece by piece: the process is going away.
    _exit(0);
}
