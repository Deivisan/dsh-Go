/**
 * DeiviCel — provider de speech-to-text Groq Whisper Large V3 Turbo para o DSH Web.
 *
 * Registra o provider `groq-whisper` no serviço speech-to-text do DSH. Cada
 * gravação (WAV 16 kHz mono PCM16) é enviada em multipart para
 * /openai/v1/audio/transcriptions da Groq; a chave vem de GROQ_API_KEY no
 * ambiente do processo (nunca é logada nem impressa).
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
  maxResponseBytes: 64 * 1024,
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

async function transcribe(options, input, signal) {
  const started = performance.now()
  const audioSeconds = waveSeconds(input.audio, options.maxDurationSeconds, options.maxRequestBytes)
  const apiKey = (process.env.GROQ_API_KEY || '').trim()
  if (!apiKey) {
    throw new SpeechTranscriptionError('api-key-invalid', 'GROQ_API_KEY is not configured in the DSH Web process environment')
  }
  const fields = { model: options.model, response_format: 'json', temperature: '0' }
  if (input.language && input.language !== 'auto') fields.language = input.language
  const { body, contentType } = multipart(input.audio, fields)
  const timeout = AbortSignal.timeout(options.timeoutMs)
  const combined = AbortSignal.any([signal, timeout])

  let response
  try {
    response = await fetch(options.endpoint, {
      method: 'POST',
      redirect: 'error',
      signal: combined,
      body,
      headers: { authorization: `Bearer ${apiKey}`, 'content-type': contentType },
    })
  } catch (error) {
    if (signal.aborted) throw error
    if (timeout.aborted) throw new SpeechTranscriptionError('timeout', `no response within ${options.timeoutMs} ms`)
    const cause = error && error.cause instanceof Error ? `: ${error.cause.message}` : ''
    throw new SpeechTranscriptionError('service-unavailable', `Groq request failed${cause}`)
  }

  let raw = ''
  try {
    raw = await response.text()
  } catch (error) {
    if (signal.aborted) throw error
    if (timeout.aborted) throw new SpeechTranscriptionError('timeout', `no response within ${options.timeoutMs} ms`)
    throw new SpeechTranscriptionError('service-unavailable', 'Groq response was interrupted')
  }
  if (raw.length > options.maxResponseBytes) {
    throw new SpeechTranscriptionError('service-error', 'Groq response exceeds the configured limit')
  }
  let payload
  try { payload = JSON.parse(raw) } catch { payload = undefined }
  if (response.status === 200) {
    if (payload && typeof payload.text === 'string') {
      return { text: payload.text, audioSeconds, inferenceSeconds: (performance.now() - started) / 1000 }
    }
    throw new SpeechTranscriptionError('service-error', 'Groq returned an invalid transcription payload')
  }
  const detail = payload && payload.error && typeof payload.error.message === 'string'
    ? `: ${payload.error.message.slice(0, 200)}` : ''
  const diagnostic = `Groq HTTP ${response.status}${detail}`
  console.error('[deivicel-stt-groq]', diagnostic)
  throw new SpeechTranscriptionError(statusCode(response.status), diagnostic)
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
  console.log(`[deivicel-stt-groq] provider ${options.providerId} ready (model=${options.model})`)
}
