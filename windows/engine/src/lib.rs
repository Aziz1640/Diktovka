use std::ffi::{CStr, CString, c_char};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tinyasr::{Files, Models, Transcription};

static ENGINE: Mutex<Option<(PathBuf, Models)>> = Mutex::new(None);
// These positions match the menu IDs stored by the Windows app.
const LANGUAGES: [&str; 5] = ["uz-Latn", "uz-Cyrl", "ru", "en", "uz-Latn"];

fn transcribe(directory: &Path, pcm: &[i16], language: usize) -> Option<CString> {
    let code = LANGUAGES.get(language)?;
    if pcm.len() < 1600 {
        return Some(CString::default());
    }
    let model_file = if code.starts_with("uz-") { "uz.tzf" } else { "en-ru-uk.tzf" };
    let model_path = directory.join(model_file);
    let mut engine = ENGINE.lock().ok()?;
    if engine.as_ref().is_none_or(|(path, _)| *path != model_path) {
        let asr = std::fs::read(&model_path).ok()?;
        let vad = std::fs::read(directory.join("silero_vad.onnx")).ok()?;
        let mut models = Models::load(Files { asr: &asr, vad: &vad }).ok()?;
        let threads = std::thread::available_parallelism().map_or(1, |count| count.get().min(4));
        models.set_threads(threads);
        *engine = Some((model_path, models));
    }

    let (_, models) = engine.as_ref()?;
    if !models.langs().contains(code) {
        return None;
    }
    let audio: Vec<f32> = pcm.iter().map(|&sample| f32::from(sample) / 32768.0).collect();
    let mut result = String::new();
    for word in Transcription::new(models, &audio, &[*code], 4).flatten() {
        if word.text.is_empty() {
            continue;
        }
        if !result.is_empty() && !word.join {
            result.push(' ');
        }
        if language == 0 {
            for character in word.text.chars() {
                match character {
                    'ç' => result.push_str("ch"),
                    'Ç' => result.push_str("Ch"),
                    'ş' => result.push_str("sh"),
                    'Ş' => result.push_str("Sh"),
                    'ö' => result.push_str("o‘"),
                    'Ö' => result.push_str("O‘"),
                    'ğ' => result.push_str("g‘"),
                    'Ğ' => result.push_str("G‘"),
                    character => result.push(character),
                }
            }
        } else {
            result.push_str(&word.text);
        }
    }
    CString::new(result.trim()).ok()
}

/// Returns UTF-8 owned by the caller, or null if the model could not be read.
///
/// # Safety
/// `directory` is a valid C string and `pcm` points to `count` samples for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn diktovka_transcribe(
    directory: *const c_char,
    pcm: *const i16,
    count: usize,
    language: u32,
) -> *mut c_char {
    if directory.is_null() || pcm.is_null() || count > 16_000 * 300 {
        return std::ptr::null_mut();
    }
    let directory = unsafe { CStr::from_ptr(directory) };
    let Ok(directory) = directory.to_str() else {
        return std::ptr::null_mut();
    };
    let pcm = unsafe { std::slice::from_raw_parts(pcm, count) };
    transcribe(Path::new(directory), pcm, language as usize)
        .map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// Only pass a pointer once, and only if returned by `diktovka_transcribe`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn diktovka_free(text: *mut c_char) {
    if !text.is_null() {
        drop(unsafe { CString::from_raw(text) });
    }
}
