#ifndef DIKTOVKA_UZBEK_TTS_H
#define DIKTOVKA_UZBEK_TTS_H

#include <stddef.h>
#include <stdint.h>

typedef struct DiktovkaTTS DiktovkaTTS;

DiktovkaTTS *diktovka_tts_open(const char *model_path);
void diktovka_tts_close(DiktovkaTTS *tts);
float *diktovka_tts_generate(DiktovkaTTS *tts, const int64_t *tokens, const int64_t *stress,
                            size_t count, size_t *sample_count);

#endif
