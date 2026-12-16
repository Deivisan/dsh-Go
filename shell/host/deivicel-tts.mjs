/**
 * DeiviCel — providers de text-to-speech (leitura em voz alta) para o DSH Web.
 *
 * Registra dois providers no serviço `textToSpeech` do DSH:
 *  - `cartesia-tts`: Cartesia Sonic (streaming PCM 16-bit mono 24 kHz), vozes
 *    brasileiras (larissa, beatriz, isabella, rafael, tiago, heitor);
 *  - `elevenlabs-tts`: ElevenLabs Flash v2.5 (PCM 24 kHz), vozes multilíngues
 *    (sarah, roger, laura, george, alice, liam).
 *
 * As chaves vêm de CARTESIA_API_KEY e ELEVENLABS_API_KEY no ambiente do
 * processo (nunca são logadas nem impressas).
 */
import { SpeechSynthesisError } from '@deepseek-ai/dsh-text-to-speech'

export const name = 'deivicel-tts'
export const inject = ['textToSpeech']

const CARTESIA_VOICES = Object.freeze([
  ['larissa', '8d826d43-20ad-4c56-8d37-1048eccca1bf'], // feminina BR, amigável
  ['beatriz', 'd4b44b9a-82bc-4b65-b456-763fce4c52f9'], // feminina BR, natural
  ['isabella', 'c9611be8-aae9-4a93-bb1c-98dd6b7d52a4'], // feminina BR, expressiva
  ['rafael', '07b6f895-78b9-4921-8e10-8a21c99c2e8a'], // masculina BR, carismática
  ['tiago', '6a360542-a117-4ed5-9e09-e8bf9b05eabb'], // masculina BR, calma
  ['heitor', 'b0f46533-d4bb-493f-a26f-a99e1f2e86e3'], // masculina BR, jovem
])

const ELEVEN_VOICES = Object.freeze([
  ['sarah', 'EXAVITQu4vr4xnSDxMaL'],
  ['roger', 'CwhRBWXzGAHq8TQ4Fs17'],
  ['laura', 'FGY2WhTYpPnrIDTdsKH5'],
  ['george', 'JBFqnCBsd6RMkjVDRZzb'],
  ['alice', 'Xb7hH8MSUJpSbSDYk0k2'],
  ['liam', 'TX3LPaxmHKxFdv7VOQHJ'],
])

const DEFAULTS = Object.freeze({
  cartesiaProviderId: 'cartesia-tts',
  cartesiaModel: 'sonic-3.5',
  cartesiaVersion: '2026-08-14',
  cartesiaEndpoint: 'https://api.cartesia.ai/tts/bytes',
  cartesiaLanguage: 'pt',
  elevenProviderId: 'elevenlabs-tts',
  elevenModel: 'eleven_flash_v2_5',
  elevenEndpoint: 'https://api.elevenlabs.io/v1/text-to-speech',
  timeoutMs: 30000,
  maxCharacters: 5000,
})

function statusCode(status) {
  if (status === 401 || status === 403) return 'api-key-invalid'
  if (status === 402) return 'quota-exceeded'
  if (status === 400 || status === 413 || status === 422) return 'text-rejected'
  if (status === 404) return 'service-unavailable'
  if (status === 408 || status === 504) return 'timeout'
  if (status === 429 || status === 503) return 'rate-limited'
  return 'service-error'
}

function errorDetail(raw) {
  if (!raw) return ''
  try {
    const json = JSON.parse(raw)
    const message = json?.error?.message ?? json?.message ?? json?.detail?.message ?? json?.detail
    if (typeof message === 'string' && message.trim()) return `: ${message.trim().slice(0, 200)}`
  } catch { /* non-JSON body */ }
  const trimmed = raw.replace(/\s+/g, ' ').trim()
  return trimmed ? `: ${trimmed.slice(0, 160)}` : ''
}

async function* streamAudio({ url, headers, body, signal, timeoutMs, providerName, envKey, apiKey }) {
  const timeout = AbortSignal.timeout(timeoutMs)
  const combined = signal ? AbortSignal.any([signal, timeout]) : timeout
  let response
  try {
    response = await fetch(url, {
      method: 'POST',
      redirect: 'error',
      headers,
      body: JSON.stringify(body),
      signal: combined,
    })
  } catch (error) {
    if (signal?.aborted) throw error
    if (timeout.aborted) throw new SpeechSynthesisError('timeout', `${providerName}: no response within ${timeoutMs} ms`)
    const cause = error && error.cause instanceof Error ? `: ${error.cause.message}` : ''
    throw new SpeechSynthesisError('service-unavailable', `${providerName} request failed${cause}`)
  }
  if (response.status !== 200) {
    let raw = ''
    try { raw = (await response.text()).slice(0, 2048) } catch { /* status already decided */ }
    const diagnostic = `${providerName} HTTP ${response.status}${errorDetail(raw)}`
    console.error('[deivicel-tts]', diagnostic)
    throw new SpeechSynthesisError(statusCode(response.status), diagnostic)
  }
  if (!response.body) throw new SpeechSynthesisError('service-error', `${providerName} returned no audio body`)
  try {
    for await (const chunk of response.body) {
      if (chunk && chunk.byteLength > 0) yield chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk)
    }
  } catch (error) {
    if (signal?.aborted) throw error
    if (timeout.aborted) throw new SpeechSynthesisError('timeout', `${providerName}: audio stream timed out`)
    throw new SpeechSynthesisError('service-error', `${providerName} audio stream failed: ${error instanceof Error ? error.message : String(error)}`)
  }
}

async function* synthesizeCartesia(options, input, signal) {
  const apiKey = (process.env.CARTESIA_API_KEY || '').trim()
  if (!apiKey) {
    throw new SpeechSynthesisError('api-key-invalid', 'CARTESIA_API_KEY is not configured in the DSH Web process environment')
  }
  const entry = CARTESIA_VOICES.find(([id]) => id === input.voice) || CARTESIA_VOICES[0]
  const payload = {
    model_id: options.cartesiaModel,
    transcript: input.text,
    voice: { mode: 'id', id: entry[1] },
    output_format: { container: 'raw', encoding: 'pcm_s16le', sample_rate: 24000 },
  }
  if (options.cartesiaLanguage) payload.language = options.cartesiaLanguage
  yield* streamAudio({
    url: options.cartesiaEndpoint,
    headers: {
      authorization: `Bearer ${apiKey}`,
      'cartesia-version': options.cartesiaVersion,
      'content-type': 'application/json',
    },
    body: payload,
    signal,
    timeoutMs: options.timeoutMs,
    providerName: 'Cartesia',
  })
}

async function* synthesizeElevenLabs(options, input, signal) {
  const apiKey = (process.env.ELEVENLABS_API_KEY || '').trim()
  if (!apiKey) {
    throw new SpeechSynthesisError('api-key-invalid', 'ELEVENLABS_API_KEY is not configured in the DSH Web process environment')
  }
  const entry = ELEVEN_VOICES.find(([id]) => id === input.voice) || ELEVEN_VOICES[0]
  const url = `${options.elevenEndpoint}/${encodeURIComponent(entry[1])}/stream?output_format=pcm_24000`
  yield* streamAudio({
    url,
    headers: {
      'xi-api-key': apiKey,
      'content-type': 'application/json',
    },
    body: { text: input.text, model_id: options.elevenModel },
    signal,
    timeoutMs: options.timeoutMs,
    providerName: 'ElevenLabs',
  })
}

export function apply(ctx, config) {
  const options = { ...DEFAULTS, ...(config && typeof config === 'object' ? config : {}) }
  ctx.effect(() => ctx.textToSpeech.register({
    info: {
      id: options.cartesiaProviderId,
      name: 'Cartesia Sonic (PT-BR)',
      location: 'cloud',
      audio: { encoding: 'pcm-s16le', sampleRate: 24000 },
      maxCharacters: options.maxCharacters,
      voices: CARTESIA_VOICES.map(([id]) => id),
    },
    synthesize: (input, signal) => synthesizeCartesia(options, input, signal),
  }), 'deivicel-tts: cartesia')
  ctx.effect(() => ctx.textToSpeech.register({
    info: {
      id: options.elevenProviderId,
      name: 'ElevenLabs Flash v2.5',
      location: 'cloud',
      audio: { encoding: 'pcm-s16le', sampleRate: 24000 },
      maxCharacters: options.maxCharacters,
      voices: ELEVEN_VOICES.map(([id]) => id),
    },
    synthesize: (input, signal) => synthesizeElevenLabs(options, input, signal),
  }), 'deivicel-tts: elevenlabs')
  const hasC = Boolean((process.env.CARTESIA_API_KEY || '').trim())
  const hasE = Boolean((process.env.ELEVENLABS_API_KEY || '').trim())
  console.log(`[deivicel-tts] providers ready: ${options.cartesiaProviderId} (model=${options.cartesiaModel}, key=${hasC ? 'ok' : 'missing'}), ${options.elevenProviderId} (model=${options.elevenModel}, key=${hasE ? 'ok' : 'missing'})`)
}
