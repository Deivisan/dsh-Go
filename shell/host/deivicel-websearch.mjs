/**
 * DeiviCel — provedor de busca web do DSH (`ctx.web`) sem DeepSeek original.
 *
 * Cascata automática: Exa → Tavily → Firecrawl, usando as chaves já
 * presentes no ambiente do dsh-web (EXA_API_KEY, TAVILY_API_KEY,
 * FIRECRAWL_API_KEY carregadas de ~/.secrets/env pelo dsh-web-serve.sh).
 * Sem chave configurada o provedor fica indisponível e o DSH informa o erro
 * estruturado; nenhuma chamada vai para api.deepseek.com.
 *
 * Nunca loga valores de chave; só o nome do backend escolhido e a contagem
 * de fontes.
 */
export const name = 'deivicel-websearch'
export const inject = ['web']

const DEFAULTS = Object.freeze({
  providerId: 'deivicel',
  title: 'DeiviCel Search (Exa / Tavily / Firecrawl)',
  exaEndpoint: 'https://api.exa.ai/search',
  tavilyEndpoint: 'https://api.tavily.com/search',
  firecrawlEndpoint: 'https://api.firecrawl.dev/v2/search',
  timeoutMs: 25000,
  exaKeyEnv: 'EXA_API_KEY',
  tavilyKeyEnv: 'TAVILY_API_KEY',
  firecrawlKeyEnv: 'FIRECRAWL_API_KEY',
})

const clip = (value, max) => {
  const text = typeof value === 'string' ? value.trim() : ''
  if (text.length <= max) return text
  return text.slice(0, max - 1).trimEnd() + '…'
}

const source = ({ url, title, snippet, summary, publishedAt }) => {
  if (typeof url !== 'string' || url.trim() === '') return undefined
  const out = { url: url.trim() }
  if (typeof title === 'string' && title.trim() !== '') out.title = clip(title, 300)
  if (typeof snippet === 'string' && snippet.trim() !== '') out.snippet = clip(snippet, 600)
  if (typeof summary === 'string' && summary.trim() !== '') out.summary = clip(summary, 1600)
  if (typeof publishedAt === 'string' && publishedAt.trim() !== '') out.publishedAt = publishedAt.trim()
  return out
}

const dedupe = (items) => {
  const seen = new Set()
  const out = []
  for (const item of items) {
    if (!item || seen.has(item.url)) continue
    seen.add(item.url)
    out.push(item)
  }
  return out
}

function envKey(env, keyEnv) {
  if (env && typeof env === 'object') {
    const fromCtx = env(keyEnv)
    if (typeof fromCtx === 'string' && fromCtx.trim() !== '') return fromCtx.trim()
  }
  const raw = process.env[keyEnv]
  return typeof raw === 'string' ? raw.trim() : ''
}

function timeoutSignal(signal, ms) {
  const timeout = AbortSignal.timeout(ms)
  return signal ? AbortSignal.any([signal, timeout]) : timeout
}

async function postJson(url, headers, body, signal, timeoutMs) {
  let response
  try {
    response = await fetch(url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', accept: 'application/json', ...headers },
      body: JSON.stringify(body),
      signal: timeoutSignal(signal, timeoutMs),
    })
  } catch (error) {
    const reason = error?.name === 'AbortError' || error?.name === 'TimeoutError'
      ? 'timeout/abortado'
      : String(error?.message || error)
    throw new Error(`${new URL(url).host}: ${reason}`)
  }
  const text = await response.text()
  if (!response.ok) {
    throw new Error(`${new URL(url).host}: HTTP ${response.status}${text ? ' — ' + clip(text.replace(/\s+/g, ' '), 180) : ''}`)
  }
  try {
    return JSON.parse(text)
  } catch {
    throw new Error(`${new URL(url).host}: resposta não-JSON`)
  }
}

async function searchExa(query, limit, signal, options, env) {
  const key = envKey(env, options.exaKeyEnv)
  if (!key) throw new Error('EXA_API_KEY ausente')
  const data = await postJson(options.exaEndpoint, { 'x-api-key': key }, {
    query,
    numResults: limit,
    type: 'auto',
    contents: { text: { maxCharacters: 1200 } },
  }, signal, options.timeoutMs)
  const results = Array.isArray(data?.results) ? data.results : []
  const sources = results.map(item => source({
    url: item?.url ?? item?.id,
    title: item?.title,
    snippet: item?.summary ?? item?.highlights?.[0] ?? item?.text,
    summary: item?.text,
    publishedAt: item?.publishedDate,
  })).filter(Boolean)
  return dedupe(sources).slice(0, limit)
}

async function searchTavily(query, limit, signal, options, env) {
  const key = envKey(env, options.tavilyKeyEnv)
  if (!key) throw new Error('TAVILY_API_KEY ausente')
  const data = await postJson(options.tavilyEndpoint, { authorization: `Bearer ${key}` }, {
    query,
    max_results: limit,
    search_depth: 'basic',
    include_answer: false,
  }, signal, options.timeoutMs)
  const results = Array.isArray(data?.results) ? data.results : []
  const sources = results.map(item => source({
    url: item?.url,
    title: item?.title,
    snippet: item?.content,
    summary: item?.raw_content ?? item?.content,
    publishedAt: item?.published_date,
  })).filter(Boolean)
  return dedupe(sources).slice(0, limit)
}

async function searchFirecrawl(query, limit, signal, options, env) {
  const key = envKey(env, options.firecrawlKeyEnv)
  if (!key) throw new Error('FIRECRAWL_API_KEY ausente')
  const data = await postJson(options.firecrawlEndpoint, { authorization: `Bearer ${key}` }, {
    query,
    limit,
  }, signal, options.timeoutMs)
  const results = Array.isArray(data?.data) ? data.data : Array.isArray(data?.data?.web) ? data.data.web : []
  const sources = results.map(item => source({
    url: item?.url,
    title: item?.title,
    snippet: item?.description ?? item?.markdown,
    summary: item?.markdown,
  })).filter(Boolean)
  return dedupe(sources).slice(0, limit)
}

function createProvider(options, ctx) {
  const env = (name) => {
    try {
      const launch = ctx.get?.('launchEnvironment')
      return typeof launch?.get === 'function' ? launch.get(name)?.value : undefined
    } catch {
      return undefined
    }
  }
  const backends = [
    ['exa', searchExa],
    ['tavily', searchTavily],
    ['firecrawl', searchFirecrawl],
  ]
  return {
    id: options.providerId,
    title: options.title,
    description: {
      en: 'Searches with Exa, falling back to Tavily and Firecrawl using the keys already configured on this device. No DeepSeek API.',
      pt: 'Busca com Exa, com fallback para Tavily e Firecrawl usando as chaves já configuradas neste aparelho. Sem API da DeepSeek.',
    },
    available: () => envKey(env, options.exaKeyEnv) !== '' || envKey(env, options.tavilyKeyEnv) !== '' || envKey(env, options.firecrawlKeyEnv) !== '',
    async ready() {
      return this.available()
    },
    async search(request, signal) {
      const query = String(request?.query ?? '').trim()
      if (!query) throw new Error('consulta de busca vazia')
      const limit = Math.max(1, Math.min(Number(request?.maxResults) || 8, 20))
      const errors = []
      for (const [id, run] of backends) {
        if (signal?.aborted) throw new Error('busca cancelada')
        try {
          const sources = await run(query, limit, signal, options, env)
          if (sources.length > 0) {
            console.log(`[deivicel-websearch] backend=${id} sources=${sources.length}`)
            return {
              content: `Search backend: DeiviCel Search (${id}).`,
              sources,
              truncated: false,
            }
          }
          errors.push(`${id}: sem resultados`)
        } catch (error) {
          errors.push(`${id}: ${error?.message || error}`)
        }
      }
      throw new Error(`Busca DeiviCel indisponível (${errors.join('; ') || 'nenhuma chave configurada'})`)
    },
  }
}

export function apply(ctx, config) {
  const options = { ...DEFAULTS, ...(config && typeof config === 'object' ? config : {}) }
  const provider = createProvider(options, ctx)
  ctx.effect(() => ctx.web.registerSearchProvider(provider), 'deivicel-websearch: provider')
  const keys = [
    ['exa', envKey(undefined, options.exaKeyEnv)],
    ['tavily', envKey(undefined, options.tavilyKeyEnv)],
    ['firecrawl', envKey(undefined, options.firecrawlKeyEnv)],
  ].map(([id, key]) => `${id}:${key ? 'ok' : 'missing'}`).join(', ')
  console.log(`[deivicel-websearch] provider ${options.providerId} ready (${keys})`)
}
