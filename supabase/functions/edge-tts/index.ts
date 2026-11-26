// supabase/functions/edge-tts/index.ts
// Edge Function: convierte texto a audio MP3 con las voces neuronales de
// Microsoft Edge (gratis y sin API key).
//
// Se usa el paquete npm `msedge-tts`, que ya implementa el DRM vigente
// (Sec-MS-GEC v2). El paquete Dart `edge_tts` usa un DRM antiguo y Microsoft
// le responde 403, por eso aqui se genera el audio en el servidor y la app
// solo reproduce los bytes (funciona igual en web y en movil).
//
// Solo usuarios autenticados.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { MsEdgeTTS, OUTPUT_FORMAT } from 'npm:msedge-tts@2.1.1'

// ── Configuración ──────────────────────────────────────────────────────
const SUPABASE_URL = Deno.env.get('SUPABASE_URL') ?? ''

// Voces neuronales en español, de más natural a menos.
const VOCES_POR_DEFECTO = [
  'es-MX-DaliaNeural',
  'es-ES-ElviraNeural',
  'es-US-JennyNeural',
]

// Prosodia por defecto: un poco más pausada y con un toque de tono, que
// suena más natural que la velocidad por defecto.
const PROSODIA_POR_DEFECTO = {
  rate: '-5%',
  pitch: '+2Hz',
  volume: '+0%',
}

// ── CORS ───────────────────────────────────────────────────────────────
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  })
}

function binario(bytes: Uint8Array): Response {
  return new Response(bytes as unknown as BodyInit, {
    status: 200,
    headers: {
      ...corsHeaders,
      'Content-Type': 'audio/mpeg',
      'Content-Length': String(bytes.byteLength),
      'Cache-Control': 'no-store',
    },
  })
}

/** Elige la mejor voz en español disponible en el servicio. */
async function mejorVoz(): Promise<string> {
  try {
    const tts = new MsEdgeTTS()
    const voces = await tts.getVoices()
    const enEspanol = voces
      .filter((v) => (v.ShortName ?? '').toLowerCase().startsWith('es-'))
      .map((v) => v.ShortName)

    for (const preferida of VOCES_POR_DEFECTO) {
      if (enEspanol.includes(preferida)) return preferida
    }
    if (enEspanol.length > 0) return enEspanol.sort()[0]
  } catch (err) {
    console.error(`No se pudo listar las voces: ${String(err)}`)
  }
  return VOCES_POR_DEFECTO[0]
}

/** Genera el MP3 en memoria y devuelve los bytes. */
async function sintetizar(
  texto: string,
  voz: string,
  prosodia: { rate?: string; pitch?: string; volume?: string },
): Promise<Uint8Array> {
  const tts = new MsEdgeTTS()
  await tts.setMetadata(
    voz,
    OUTPUT_FORMAT.AUDIO_24KHZ_48KBITRATE_MONO_MP3,
  )

  const { audioStream } = tts.toStream(texto, prosodia)

  const trozos: Uint8Array[] = []
  for await (const trozo of audioStream) {
    trozos.push(trozo instanceof Uint8Array ? trozo : new Uint8Array(trozo))
  }

  const total = trozos.reduce((n, t) => n + t.byteLength, 0)
  const audio = new Uint8Array(total)
  let offset = 0
  for (const t of trozos) {
    audio.set(t, offset)
    offset += t.byteLength
  }
  return audio
}

Deno.serve(async (req) => {
  // Preflight CORS.
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }
  if (req.method !== 'POST') {
    return json({ error: 'Método no permitido' }, 405)
  }

  try {
    // 1. Verificar autenticación (jwt del header).
    const authHeader = req.headers.get('Authorization') ?? ''
    const jwt = authHeader.replace('Bearer ', '').trim()
    if (!jwt) return json({ error: 'No autenticado' }, 401)

    const supabaseAdmin = createClient(
      SUPABASE_URL,
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      { auth: { autoRefreshToken: false, persistSession: false } },
    )
    const { data: userData, error: userError } = await supabaseAdmin.auth
      .getUser(jwt)
    if (userError || !userData?.user) {
      return json({ error: 'Token inválido' }, 401)
    }

    // 2. Texto a sintetizar.
    const body = (await req.json().catch(() => ({}))) as Record<string, unknown>
    const texto = typeof body?.texto === 'string' ? body.texto.trim() : ''
    if (!texto) return json({ error: 'Falta el texto' }, 400)

    const vozPedida = typeof body?.voz === 'string' ? body.voz : ''
    const voz = vozPedida || (await mejorVoz())

    const prosodia = {
      rate: typeof body?.rate === 'string' ? body.rate : PROSODIA_POR_DEFECTO.rate,
      pitch: typeof body?.pitch === 'string' ? body.pitch : PROSODIA_POR_DEFECTO.pitch,
      volume: typeof body?.volume === 'string'
        ? body.volume
        : PROSODIA_POR_DEFECTO.volume,
    }

    // 3. Generar el audio.
    const audio = await sintetizar(texto, voz, prosodia)
    if (audio.byteLength === 0) {
      return json({ error: 'No se generó audio' }, 502)
    }

    console.log(
      `TTS: ${texto.length} caracteres, voz ${voz}, ${audio.byteLength} bytes`,
    )

    // 4. Devolver el MP3.
    return binario(audio)
  } catch (err) {
    console.error(`Error generando el audio: ${String(err)}`)
    return json({ error: `Error interno: ${String(err)}` }, 500)
  }
})
