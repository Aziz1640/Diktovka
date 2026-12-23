#include "UzbekTTS.h"

#include <onnxruntime_c_api.h>
#include <stdlib.h>
#include <string.h>

struct DiktovkaTTS {
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
};

static int failed(const OrtApi *api, OrtStatus *status) {
    if (!status) return 0;
    api->ReleaseStatus(status);
    return 1;
}

DiktovkaTTS *diktovka_tts_open(const char *model_path) {
    DiktovkaTTS *tts = calloc(1, sizeof(*tts));
    if (!tts) return NULL;

    tts->api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    const OrtApi *api = tts->api;
    if (!api) {
        free(tts);
        return NULL;
    }

    OrtSessionOptions *options = NULL;
    int error = failed(api, api->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "Diktovka TTS", &tts->env)) ||
        failed(api, api->CreateSessionOptions(&options)) ||
        failed(api, api->SetIntraOpNumThreads(options, 1)) ||
        failed(api, api->CreateSession(tts->env, model_path, options, &tts->session)) ||
        failed(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &tts->memory));
    if (options) api->ReleaseSessionOptions(options);
    if (error) {
        diktovka_tts_close(tts);
        return NULL;
    }
    return tts;
}

void diktovka_tts_close(DiktovkaTTS *tts) {
    if (!tts) return;
    if (tts->memory) tts->api->ReleaseMemoryInfo(tts->memory);
    if (tts->session) tts->api->ReleaseSession(tts->session);
    if (tts->env) tts->api->ReleaseEnv(tts->env);
    free(tts);
}

float *diktovka_tts_generate(DiktovkaTTS *tts, const int64_t *tokens, const int64_t *stress,
                            size_t count, size_t *sample_count) {
    *sample_count = 0;
    if (!count || count > 512) return NULL;

    const OrtApi *api = tts->api;
    const char *names[] = {"tokens", "stress", "voice", "speed", "pitch_shift", "pitch_range"};
    const char *output_name = "audio";
    int64_t sequence_shape[] = {1, (int64_t)count};
    int64_t scalar_shape[] = {1};
    int64_t voice = 0;
    float speed = 1, pitch_shift = 0, pitch_range = 1;
    struct {
        void *data;
        size_t bytes;
        ONNXTensorElementDataType type;
    } inputs[] = {
        {(void *)tokens, count * sizeof(*tokens), ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64},
        {(void *)stress, count * sizeof(*stress), ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64},
        {&voice, sizeof(voice), ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64},
        {&speed, sizeof(speed), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT},
        {&pitch_shift, sizeof(pitch_shift), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT},
        {&pitch_range, sizeof(pitch_range), ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT}
    };

    const size_t input_count = sizeof(inputs) / sizeof(inputs[0]);
    OrtValue *values[sizeof(inputs) / sizeof(inputs[0])] = {0};
    OrtValue *output = NULL;
    OrtTensorTypeAndShapeInfo *info = NULL;
    float *samples = NULL;
    void *output_data = NULL;
    size_t length = 0;
    ONNXTensorElementDataType type;
    for (size_t i = 0; i < input_count; i++) {
        if (failed(api, api->CreateTensorWithDataAsOrtValue(tts->memory,
                   inputs[i].data, inputs[i].bytes, i < 2 ? sequence_shape : scalar_shape,
                   i < 2 ? 2 : 1, inputs[i].type, &values[i]))) goto cleanup;
    }

    if (failed(api, api->Run(tts->session, NULL, names, (const OrtValue *const *)values,
                             input_count, &output_name, 1, &output)) ||
        failed(api, api->GetTensorTypeAndShape(output, &info)) ||
        failed(api, api->GetTensorElementType(info, &type)) ||
        type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ||
        failed(api, api->GetTensorShapeElementCount(info, &length)) ||
        !length || length > 24000 * 120 ||
        failed(api, api->GetTensorMutableData(output, &output_data))) goto cleanup;

    samples = malloc(length * sizeof(*samples));
    if (samples) {
        memcpy(samples, output_data, length * sizeof(*samples));
        *sample_count = length;
    }

cleanup:
    if (info) api->ReleaseTensorTypeAndShapeInfo(info);
    if (output) api->ReleaseValue(output);
    for (size_t i = 0; i < input_count; i++) {
        if (values[i]) api->ReleaseValue(values[i]);
    }
    return samples;
}
