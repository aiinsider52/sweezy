import { NextRequest } from 'next/server'
import { serverFetch } from '@/lib/server'

// The type follows from the variant, never from what an answer or a file says about itself.
const contentTypes: Record<string, string> = { thumb: 'image/jpeg', full: 'image/jpeg', audio: 'audio/mp4' }
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i

export async function GET(request: NextRequest, { params }: { params: Promise<{ id: string; variant: string }> }) {
  const { id, variant } = await params
  if (!uuid.test(id) || !Object.hasOwn(contentTypes, variant)) return new Response(null, { status: 404 })
  const response = await serverFetch(`/admin/chat/messages/${id}/media/${variant}`)
  if (!response.ok) return new Response(null, { status: response.status })

  const data = await response.arrayBuffer()
  const headers: Record<string, string> = {
    'Content-Type': contentTypes[variant],
    'X-Content-Type-Options': 'nosniff',
    'Content-Disposition': 'attachment',
    'Cross-Origin-Resource-Policy': 'same-origin',
    'Cache-Control': 'private, no-store',
    'Accept-Ranges': 'bytes',
  }
  // Safari plays a sound only if the server can answer with a part of it.
  const range = /^bytes=(\d+)-(\d*)$/.exec(request.headers.get('range') ?? '')
  if (!range) return new Response(data, { headers })
  const start = Number(range[1])
  const end = Math.min(range[2] ? Number(range[2]) : Infinity, data.byteLength - 1)
  if (start > end) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${data.byteLength}` } })
  headers['Content-Range'] = `bytes ${start}-${end}/${data.byteLength}`
  return new Response(data.slice(start, end + 1), { status: 206, headers })
}
