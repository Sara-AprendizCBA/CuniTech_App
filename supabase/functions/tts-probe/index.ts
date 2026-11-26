// TEMPORAL: prueba definitiva del WebSocket de Edge TTS desde Deno con un
// DRM v2 VALIDO (importamos el hash del paquete oficial).
import WebSocket from 'npm:ws'
import { hashSecMsGecV2 } from 'npm:msedge-tts/dist/SecMsGec.js'

const TOKEN = '6A5AA1D4EAFF4E9FB37E23D68491D6F4'
const VERSION = '2-143.0.3650.96'
const UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0'

Deno.serve(async () => {
  const resultado: Record<string, unknown> = {}

  try {
    const ticks = Math.floor(Date.now() / 1000) + 11644473600
    const windowsTicks = (ticks - (ticks % 300)) * 10000000
    const gec = await hashSecMsGecV2(`${windowsTicks}${TOKEN}`)
    resultado['gec'] = gec

    const url =
      `wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1?TrustedClientToken=${TOKEN}&ConnectionId=${Date.now().toString(16)}&Sec-MS-GEC=${gec}&Sec-MS-GEC-Version=${VERSION}`

    await new Promise<void>((resolve) => {
      const ws = new WebSocket(url, {
        headers: {
          'User-Agent': UA,
          Origin: 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold',
        },
      })
      const t = setTimeout(() => {
        try {
          ws.terminate()
        } catch { /* ignore */ }
        resultado['ws'] = 'timeout'
        resolve()
      }, 20000)
      ws.on('open', () => {
        clearTimeout(t)
        resultado['ws'] = 'ABIERTO'
        ws.close()
        resolve()
      })
      ws.on('error', (e: Error) => {
        clearTimeout(t)
        resultado['ws_error'] = e.message
        resolve()
      })
      ws.on('unexpected-response', (_req: unknown, res: { statusCode: number }) => {
        clearTimeout(t)
        resultado['ws'] = `HTTP ${res.statusCode}`
        resolve()
      })
    })
  } catch (e) {
    resultado['error'] = String(e)
  }

  return new Response(JSON.stringify(resultado), {
    headers: { 'Content-Type': 'application/json' },
  })
})
