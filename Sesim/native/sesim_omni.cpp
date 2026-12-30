// Sesim <-> omnivoice.cpp JNI köprüsü.
// Model bir kez yüklenir ve bellekte tutulur; ses referansı bir kez çıkarılıp
// (ov_extract_voice_ref) kodlar halinde saklanır; her cümlede yalnızca sentez çalışır.
#include <jni.h>
#include <android/log.h>
#include <string>
#include <vector>
#include "omnivoice.h"

#define TAG "SesimOmni"

namespace {

// JNI'nin "modified UTF-8"i yerine standart UTF-8 (emoji vb. dahil) üret.
std::string utf8(JNIEnv* env, jstring s) {
    std::string out;
    if (!s) return out;
    const jchar* p = env->GetStringChars(s, nullptr);
    const jsize n = env->GetStringLength(s);
    for (jsize i = 0; i < n; ++i) {
        uint32_t cp = p[i];
        if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < n && p[i + 1] >= 0xDC00 && p[i + 1] <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (p[++i] - 0xDC00);
        } else if (cp >= 0xD800 && cp <= 0xDFFF) {
            cp = 0xFFFD;
        }
        if (cp < 0x80) out += char(cp);
        else if (cp < 0x800) { out += char(0xC0 | (cp >> 6)); out += char(0x80 | (cp & 63)); }
        else if (cp < 0x10000) { out += char(0xE0 | (cp >> 12)); out += char(0x80 | ((cp >> 6) & 63)); out += char(0x80 | (cp & 63)); }
        else { out += char(0xF0 | (cp >> 18)); out += char(0x80 | ((cp >> 12) & 63)); out += char(0x80 | ((cp >> 6) & 63)); out += char(0x80 | (cp & 63)); }
    }
    env->ReleaseStringChars(s, p);
    return out;
}

void log_cb(ov_log_level level, const char* msg, void*) {
    int prio = level >= OV_LOG_ERROR ? ANDROID_LOG_ERROR : level >= OV_LOG_WARN ? ANDROID_LOG_WARN : ANDROID_LOG_INFO;
    __android_log_print(prio, TAG, "%s", msg);
}

// Kotlin'deki sink: onChunk(float[]) : Boolean ve isCancelled() : Boolean
struct Sink {
    JavaVM* vm;
    jobject obj;
    jmethodID method;
    jmethodID cancelled;
};

bool is_cancelled(void* user) {
    auto* sink = static_cast<Sink*>(user);
    JNIEnv* env = nullptr;
    bool attached = false;
    if (sink->vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
        if (sink->vm->AttachCurrentThread(&env, nullptr) != JNI_OK) return true;
        attached = true;
    }
    jboolean c = env->CallBooleanMethod(sink->obj, sink->cancelled);
    if (env->ExceptionCheck()) { env->ExceptionClear(); c = JNI_TRUE; }
    if (attached) sink->vm->DetachCurrentThread();
    return c;
}

bool on_chunk(const float* samples, int n, void* user) {
    auto* sink = static_cast<Sink*>(user);
    JNIEnv* env = nullptr;
    bool attached = false;
    if (sink->vm->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
        if (sink->vm->AttachCurrentThread(&env, nullptr) != JNI_OK) return false;
        attached = true;
    }
    jfloatArray arr = env->NewFloatArray(n);
    env->SetFloatArrayRegion(arr, 0, n, samples);
    jboolean keep = env->CallBooleanMethod(sink->obj, sink->method, arr);
    env->DeleteLocalRef(arr);
    bool ok = !env->ExceptionCheck() && keep;
    if (env->ExceptionCheck()) env->ExceptionClear();
    if (attached) sink->vm->DetachCurrentThread();
    return ok;
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_sesim_app_OmniVoice_nativeLoad(JNIEnv* env, jclass, jstring model, jstring codec) {
    ov_log_set(log_cb, nullptr);
    std::string m = utf8(env, model), c = utf8(env, codec);
    ov_init_params p{};
    ov_init_default_params(&p);
    p.model_path = m.c_str();
    p.codec_path = c.c_str();
    p.use_fa = false;  // yalnızca CPU
    return reinterpret_cast<jlong>(ov_init(&p));
}

JNIEXPORT void JNICALL
Java_com_sesim_app_OmniVoice_nativeFree(JNIEnv*, jclass, jlong ctx) {
    if (ctx) ov_free(reinterpret_cast<ov_context*>(ctx));
}

JNIEXPORT jstring JNICALL
Java_com_sesim_app_OmniVoice_nativeLastError(JNIEnv* env, jclass) {
    const char* e = ov_last_error();
    return env->NewStringUTF(e ? e : "");
}

// 24 kHz mono referans sesten ses kodlarını çıkarır.
// Dönüş: [ref_T, num_codebooks, kodlar...] ya da hata durumunda null.
JNIEXPORT jintArray JNICALL
Java_com_sesim_app_OmniVoice_nativeExtractRef(JNIEnv* env, jclass, jlong ctx, jfloatArray audio) {
    const jsize n = env->GetArrayLength(audio);
    std::vector<float> pcm(n);
    env->GetFloatArrayRegion(audio, 0, n, pcm.data());
    ov_voice_ref ref{};
    if (ov_extract_voice_ref(reinterpret_cast<ov_context*>(ctx), pcm.data(), n, &ref) != OV_STATUS_OK) return nullptr;
    const int count = ref.ref_T * ref.num_codebooks;
    jintArray out = env->NewIntArray(2 + count);
    jint head[2] = {ref.ref_T, ref.num_codebooks};
    env->SetIntArrayRegion(out, 0, 2, head);
    env->SetIntArrayRegion(out, 2, count, reinterpret_cast<const jint*>(ref.ref_codes));
    ov_voice_ref_free(&ref);
    return out;
}

// Klonlanmış sesle konuşma üretir; bitince ses sink.onChunk(float[]) ile verilir (24 kHz).
// Dönüş: ov_status (0 = başarılı, iptal/hata negatif).
JNIEXPORT jint JNICALL
Java_com_sesim_app_OmniVoice_nativeSynthesize(JNIEnv* env, jclass, jlong ctx, jstring text, jstring lang,
                                              jstring refText, jintArray refCodes, jint steps, jobject sinkObj) {
    std::string t = utf8(env, text), l = utf8(env, lang), rt = utf8(env, refText);
    const jsize n = env->GetArrayLength(refCodes);
    std::vector<jint> codes(n);
    env->GetIntArrayRegion(refCodes, 0, n, codes.data());
    if (n < 2) return OV_STATUS_INVALID_PARAMS;

    Sink sink{};
    env->GetJavaVM(&sink.vm);
    sink.obj = env->NewGlobalRef(sinkObj);
    jclass cls = env->GetObjectClass(sinkObj);
    sink.method = env->GetMethodID(cls, "onChunk", "([F)Z");
    sink.cancelled = env->GetMethodID(cls, "isCancelled", "()Z");
    env->DeleteLocalRef(cls);

    ov_tts_params p{};
    ov_tts_default_params(&p);
    p.text = t.c_str();
    p.lang = l.c_str();
    p.ref_text = rt.c_str();
    p.ref_T = codes[0];
    p.ref_audio_tokens = reinterpret_cast<const int32_t*>(codes.data() + 2);
    if (steps > 0) p.mg_num_step = steps;  // az adım = daha hızlı, biraz daha düşük kalite
    // Tamponlu yol: ön-kodlanmış referansla akış modunda ses düzeyi normalizasyonu kapanıyor
    // (6–12 dB daha kısık); tamponlu yol tüm çıktıyı tepe değerine göre normalize eder.
    p.cancel = is_cancelled;
    p.cancel_user_data = &sink;

    ov_audio audio{};
    ov_status st = ov_synthesize(reinterpret_cast<ov_context*>(ctx), &p, &audio);
    if (st == OV_STATUS_OK && audio.n_samples > 0) on_chunk(audio.samples, audio.n_samples, &sink);
    ov_audio_free(&audio);
    env->DeleteGlobalRef(sink.obj);
    return st;
}

}  // extern "C"
