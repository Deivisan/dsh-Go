/**
 * DeiviCel — provider de speech-to-text do DSH Web com fallback automático.
 *
 * Provider principal: `groq-whisper` (Groq Whisper Large V3 Turbo, pt-BR).
 * Quando a Groq falha (ex.: limite diário 100 req/dia -> HTTP 429, timeout,
 * 5xx) ou devolve transcrição degenerada (ex.: "e aí e aí e aí"), o provider
 * tenta automaticamente, na ordem:
 *   1. Cartesia STT batch (`ink-whisper`, POST /stt, PCM s16le 16 kHz);
 *   2. ElevenLabs Scribe (`scribe_v2`, POST /v1/speech-to-text).
 *
 * As chaves vêm de GROQ_API_KEY, CARTESIA_API_KEY e ELEVENLABS_API_KEY no
 * ambiente do processo (nunca são logadas nem impressas). Logs de sucesso só
 * trazem métricas (duração, tempo de inferência, nº de chars).
 *
 * Proteções:
 *  - limite de duração/bytes alinhado ao DSH Web (300 s / 10 MiB por padrão);
 *  - detecção de loop do Whisper e retry com temperature=0.3 se fallbacks falharem;
 *  - texto final sempre com trim().
 */
import { randomUUID } from 'node:crypto'
import { SpeechTranscriptionError } from '@deepseek-ai/dsh-experimental-speech-to-text'

export const name = 'deivicel-stt-groq'
export const inject = ['speechToText']

const LANGUAGES = Object.freeze([
  'auto', 'pt', 'en', 'es', 'fr', 'de', 'it', 'nl', 'pl', 'ru', 'uk', 'tr', 'ar', 'he',
  'hi', 'bn', 'ta', 'te', 'ur', 'fa', 'vi', 'th', 'id', 'ms', 'tl', 'ja', 'ko', 'zh',
  'cs', 'da', 'fi', 'el', 'hu', 'no', 'ro', 'sk', 'sv', 'bg', 'ca', 'hr', 'lt', 'lv',
  'sl', 'sr', 'et', 'is', 'mk', 'sq', 'bs', 'ka', 'kk', 'uz', 'hy', 'ne', 'si', 'km',
  'lo', 'my', 'mn', 'am', 'sw', 'af', 'zu', 'cy', 'ga', 'gl', 'eu', 'be',
])

const DEFAULTS = Object.freeze({
  providerId: 'groq-whisper',
  displayName: 'Groq Whisper Large V3 Turbo',
  model: 'whisper-large-v3-turbo',
  endpoint: 'https://api.groq.com/openai/v1/audio/transcriptions',
  timeoutMs: 60000,
  maxRequestBytes: 24 * 1024 * 1024,
  maxDurationSeconds: 300,
  maxResponseBytes: 512 * 1024,
  cartesiaEndpoint: 'https://api.cartesia.ai/stt',
  cartesiaModel: 'ink-whisper',
  cartesiaVersion: '2026-08-14',
  cartesiaLanguage: 'pt',
  elevenEndpoint: 'https://api.elevenlabs.io/v1/speech-to-text',
  elevenModel: 'scribe_v2',
})

function ascii(bytes, offset, length) {
  return String.fromCharCode(...bytes.subarray(offset, offset + length))
}

/** Valida o WAV canônico (16 kHz mono PCM16) e devolve a duração em segundos. */
function waveSeconds(audio, maxDurationSeconds, maxBytes) {
  try {
    if (audio.byteLength > maxBytes) throw new Error(`recording is ${audio.byteLength} bytes; limit is ${maxBytes}`)
    if (audio.byteLength < 44 || ascii(audio, 0, 4) !== 'RIFF' || ascii(audio, 8, 4) !== 'WAVE') {
      throw new Error('recording is not a RIFF/WAVE file')
    }
    const view = new DataView(audio.buffer, audio.byteOffset, audio.byteLength)
    let fmt
    let dataSize
    let offset = 12
    while (offset + 8 <= audio.byteLength) {
      const id = ascii(audio, offset, 4)
      const size = view.getUint32(offset + 4, true)
      const body = offset + 8
      if (id === 'fmt ') {
        fmt = {
          format: view.getUint16(body, true),
          channels: view.getUint16(body + 2, true),
          rate: view.getUint32(body + 4, true),
          bits: view.getUint16(body + 14, true),
        }
      } else if (id === 'data') {
        dataSize = Math.min(size, Math.max(0, audio.byteLength - body))
        if (fmt) break
      }
      offset = body + size + (size % 2)
    }
    if (!fmt || dataSize === undefined) throw new Error('recording has no fmt/data chunks')
    if (fmt.format !== 1 || fmt.channels !== 1 || fmt.rate !== 16000 || fmt.bits !== 16) {
      throw new Error('recording must be 16 kHz mono PCM16')
    }
    const seconds = dataSize / (fmt.rate * 2)
    if (seconds > maxDurationSeconds) throw new Error(`recording is ${seconds.toFixed(1)}s; limit is ${maxDurationSeconds}s`)
    return seconds
  } catch (error) {
    throw new SpeechTranscriptionError('invalid-audio', error instanceof Error ? error.message : String(error), { cause: error })
  }
}

/** Detecta transcrição degenerada (frase curta repetida muitas vezes, típica de alucinação do Whisper). */
export function looksDegenerate(text) {
  const words = text.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').match(/[a-z0-9]+/g) ?? []
  if (words.length < 8) return false
  const unique = new Set(words).size
  if (unique / words.length > 0.42) return false
  if (unique / words.length < 0.16) return true
  for (let n = 1; n <= 4; n++) {
    if (words.length < n * 3) continue
    const phrase = words.slice(0, n).join(' ')
    let repeats = 0
    for (let i = 0; i + n <= words.length; i += n) {
      if (words.slice(i, i + n).join(' ') === phrase) repeats++
      else break
    }
    if (repeats >= 3 && repeats * n >= words.length * 0.6) return true
  }
  return false
}

/** Multipart manual em bytes (evita rejeições do FormData do undici em cancelamentos). */
function multipart(audio, fields) {
  const boundary = `deivicel-stt-${randomUUID()}`
  const chunks = []
  const text = (value) => chunks.push(Buffer.from(value, 'utf8'))
  text(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="recording.wav"\r\nContent-Type: audio/wav\r\n\r\n`)
  chunks.push(Buffer.from(audio))
  text('\r\n')
  for (const [key, value] of Object.entries(fields)) {
    if (value === undefined || value === null || value === '') continue
    text(`--${boundary}\r\nContent-Disposition: form-data; name="${key}"\r\n\r\n${value}\r\n`)
  }
  text(`--${boundary}--\r\n`)
  return { body: Buffer.concat(chunks), contentType: `multipart/form-data; boundary=${boundary}` }
}

function statusCode(status) {
  if (status === 401 || status === 403) return 'api-key-invalid'
  if (status === 402) return 'quota-exceeded'
  if (status === 400 || status === 413 || status === 422) return 'invalid-audio'
  if (status === 404) return 'service-unavailable'
  if (status === 408 || status === 504) return 'timeout'
  if (status === 429 || status === 503) return 'rate-limited'
  return 'service-error'
}

async function postMultipart(options, url, headers, audio, fields, signal, providerName) {
  const { body, contentType } = multipart(audio, fields)
  const timeout = AbortSignal.timeout(options.timeoutMs)
  const combined = AbortSignal.any([signal, timeout])
  let response
  try {
    response = await fetch(url, {
      method: 'POST',
      redirect: 'error',
      signal: combined,
      body,
      headers: { ...headers, 'content-type': contentType },
    })
  } catch (error) {
    if (signal.aborted) throw error
    if (timeout.aborted) throw new SpeechTranscriptionError('timeout', `${providerName}: no response within ${options.timeoutMs} ms`)
    const cause = error && error.cause instanceof Error ? `: ${error.cause.message}` : ''
    throw new SpeechTranscriptionError('service-unavailable', `${providerName} request failed${cause}`)
  }
  let raw = ''
  try {
    raw = await response.text()
  } catch (error) {
    if (signal.aborted) throw error
    if (timeout.aborted) throw new SpeechTranscriptionError('timeout', `${providerName}: response timed out`)
    throw new SpeechTranscriptionError('service-unavailable', `${providerName} response was interrupted`)
  }
  if (raw.length > options.maxResponseBytes) {
    throw new SpeechTranscriptionError('service-error', `${providerName} response exceeds the configured limit`)
  }
  let payload
  try { payload = JSON.parse(raw) } catch { payload = undefined }
  return { response, payload }
}

function openAiErrorDetail(payload) {
  return payload && payload.error && typeof payload.error.message === 'string'
    ? `: ${payload.error.message.slice(0, 200)}` : ''
}

async function transcribeGroq(options, apiKey, input, fields, signal) {
  const { response, payload } = await postMultipart(
    options, options.endpoint, { authorization: `Bearer ${apiKey}` }, input.audio, fields, signal, 'Groq',
  )
  if (response.status === 200) {
    if (payload && typeof payload.text === 'string') return payload.text.trim()
    throw new SpeechTranscriptionError('service-error', 'Groq returned an invalid transcription payload')
  }
  const diagnostic = `Groq HTTP ${response.status}${openAiErrorDetail(payload)}`
  console.error('[deivicel-stt-groq]', diagnostic)
  throw new SpeechTranscriptionError(statusCode(response.status), diagnostic)
}

async function transcribeCartesia(options, input, language, signal) {
  const apiKey = (process.env.CARTESIA_API_KEY || '').trim()
  if (!apiKey) throw new SpeechTranscriptionError('api-key-invalid', 'CARTESIA_API_KEY is not configured in the DSH Web process environment')
  const url = `${options.cartesiaEndpoint}?encoding=pcm_s16le&sample_rate=16000`
  const { response, payload } = await postMultipart(
    options, url, { authorization: `Bearer ${apiKey}`, 'cartesia-version': options.cartesiaVersion },
    input.audio, { model: options.cartesiaModel, language }, signal, 'Cartesia STT',
  )
  if (response.status === 200 && payload && typeof payload.text === 'string') return payload.text.trim()
  const detail = payload && typeof payload.message === 'string' ? `: ${payload.message.slice(0, 200)}` : ''
  const diagnostic = `Cartesia STT HTTP ${response.status}${detail}`
  console.error('[deivicel-stt-groq]', diagnostic)
  throw new SpeechTranscriptionError(response.status === 200 ? 'service-error' : statusCode(response.status), diagnostic)
}

async function transcribeElevenLabs(options, input, language, signal) {
  const apiKey = (process.env.ELEVENLABS_API_KEY || '').trim()
  if (!apiKey) throw new SpeechTranscriptionError('api-key-invalid', 'ELEVENLABS_API_KEY is not configured in the DSH Web process environment')
  const { response, payload } = await postMultipart(
    options, options.elevenEndpoint, { 'xi-api-key': apiKey }, input.audio,
    { model_id: options.elevenModel, language_code: language }, signal, 'ElevenLabs STT',
  )
  if (response.status === 200 && payload && typeof payload.text === 'string') return payload.text.trim()
  const message = payload?.detail?.message ?? payload?.detail ?? payload?.message
  const detail = typeof message === 'string' ? `: ${message.slice(0, 200)}` : ''
  const diagnostic = `ElevenLabs STT HTTP ${response.status}${detail}`
  console.error('[deivicel-stt-groq]', diagnostic)
  throw new SpeechTranscriptionError(response.status === 200 ? 'service-error' : statusCode(response.status), diagnostic)
}

async function tryFallbacks(options, input, language, signal) {
  let lastError
  for (const [label, keyEnv, fn] of [
    ['Cartesia', 'CARTESIA_API_KEY', transcribeCartesia],
    ['ElevenLabs', 'ELEVENLABS_API_KEY', transcribeElevenLabs],
  ]) {
    if (!(process.env[keyEnv] || '').trim()) continue
    const started = performance.now()
    try {
      const text = await fn(options, input, language, signal)
      console.log(`[deivicel-stt-groq] fallback ${label} ok inference=${((performance.now() - started) / 1000).toFixed(2)}s chars=${text.length}`)
      return text
    } catch (error) {
      if (signal.aborted) throw error
      lastError = error
      console.warn(`[deivicel-stt-groq] fallback ${label} failed: ${error instanceof Error ? error.message : String(error)}`)
    }
  }
  throw lastError ?? new SpeechTranscriptionError('service-unavailable', 'no fallback transcription provider configured')
}

async function transcribe(options, input, signal) {
  const started = performance.now()
  const audioSeconds = waveSeconds(input.audio, options.maxDurationSeconds, options.maxRequestBytes)
  const language = input.language && input.language !== 'auto' ? input.language : options.cartesiaLanguage
  const fields = { model: options.model, response_format: 'json', temperature: '0' }
  if (input.language && input.language !== 'auto') fields.language = input.language
  const groqKey = (process.env.GROQ_API_KEY || '').trim()

  let primaryError
  let text
  if (groqKey) {
    try {
      text = await transcribeGroq(options, groqKey, input, fields, signal)
    } catch (error) {
      if (signal.aborted) throw error
      primaryError = error
      console.warn(`[deivicel-stt-groq] primary Groq failed (${error.code || error.name}); trying fallbacks`)
    }
  } else {
    primaryError = new SpeechTranscriptionError('api-key-invalid', 'GROQ_API_KEY is not configured in the DSH Web process environment')
    console.warn('[deivicel-stt-groq] GROQ_API_KEY missing; trying fallbacks')
  }

  if (text === undefined) {
    try {
      text = await tryFallbacks(options, input, language, signal)
      const inferenceSeconds = (performance.now() - started) / 1000
      console.log(`[deivicel-stt-groq] ok via fallback audio=${audioSeconds.toFixed(1)}s inference=${inferenceSeconds.toFixed(2)}s chars=${text.length}`)
      return { text, audioSeconds, inferenceSeconds }
    } catch (fallbackError) {
      throw primaryError ?? fallbackError
    }
  }

  if (text !== '' && looksDegenerate(text)) {
    console.warn('[deivicel-stt-groq] degenerate transcript detected; trying fallbacks')
    try {
      text = await tryFallbacks(options, input, language, signal)
      const inferenceSeconds = (performance.now() - started) / 1000
      console.log(`[deivicel-stt-groq] ok via fallback audio=${audioSeconds.toFixed(1)}s inference=${inferenceSeconds.toFixed(2)}s chars=${text.length}`)
      return { text, audioSeconds, inferenceSeconds }
    } catch {
      console.warn('[deivicel-stt-groq] fallbacks failed; retrying Groq with temperature=0.3')
      try {
        const retryText = await transcribeGroq(options, groqKey, input, { ...fields, temperature: '0.3' }, signal)
        if (!looksDegenerate(retryText)) text = retryText
      } catch (error) {
        if (signal.aborted) throw error
        console.warn('[deivicel-stt-groq] degenerate retry failed; keeping first transcript')
      }
    }
  }

  const inferenceSeconds = (performance.now() - started) / 1000
  console.log(`[deivicel-stt-groq] ok audio=${audioSeconds.toFixed(1)}s inference=${inferenceSeconds.toFixed(2)}s chars=${text.length}`)
  return { text, audioSeconds, inferenceSeconds }
}

export function apply(ctx, config) {
  const options = { ...DEFAULTS, ...(config && typeof config === 'object' ? config : {}) }
  if (!LANGUAGES.includes('auto')) throw new Error('Groq STT provider must accept the auto language hint')
  ctx.effect(() => ctx.speechToText.register({
    info: {
      id: options.providerId,
      name: options.displayName,
      location: 'cloud',
      languages: LANGUAGES,
    },
    transcribe: (input, signal) => transcribe(options, input, signal),
  }), 'deivicel-stt-groq: provider')
  console.log(`[deivicel-stt-groq] provider ${options.providerId} ready (model=${options.model}; fallback=cartesia:${options.cartesiaModel},elevenlabs:${options.elevenModel})`)
}
