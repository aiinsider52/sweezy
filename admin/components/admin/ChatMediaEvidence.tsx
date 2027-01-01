"use client"

import { useState } from 'react'

export type ChatMedia = {
  kind: 'photo' | 'voice'; message_id: string; duration_ms?: number | null; caption?: string | null; removed?: boolean
}

/** The part of a case that describes a photo or voice message, or null if there is none. */
export function chatMediaOf(context: Record<string, unknown>): ChatMedia | null {
  const media = context.media as Partial<ChatMedia> | null | undefined
  return media && typeof media === 'object' && (media.kind === 'photo' || media.kind === 'voice') && typeof media.message_id === 'string'
    ? media as ChatMedia
    : null
}

/** Render it with the message id as `key`, so that the next photo starts covered again. */
export function ChatMediaEvidence({ media }: { media: ChatMedia }) {
  const [shown, setShown] = useState(false)
  const [problem, setProblem] = useState('')
  const address = (variant: string) => `/api/admin/chat/messages/${encodeURIComponent(media.message_id)}/media/${variant}`

  async function explain(variant: string) {
    const status = await fetch(address(variant), { cache: 'no-store' }).then(response => response.status, () => 0)
    setProblem(status === 404 ? 'The file was deleted.' : 'The file could not be loaded.')
  }

  return <div className="space-y-2 rounded-xl border border-white/10 bg-black/25 p-3 text-xs text-white/55">
    <div>Reported {media.kind === 'photo' ? 'photo' : 'voice message'}{media.duration_ms ? `, ${Math.round(media.duration_ms / 1000)} s` : ''}{media.removed ? ', taken back by the sender before the report' : ''}. Every look is recorded.</div>
    {problem
      ? <div role="status" className="py-4 text-center text-sm">{problem}</div>
      : media.kind === 'voice'
        ? <audio controls preload="none" src={address('audio')} onError={() => explain('audio')} className="w-full" />
        : <button type="button" onClick={() => setShown(value => !value)} aria-label={shown ? 'Cover the photo' : 'Show the photo'} className="relative block w-full overflow-hidden rounded-lg">
            {/* No next/image: a private file must not pass through the image optimizer. */}
            <img src={address(shown ? 'full' : 'thumb')} alt="Reported photo" onError={() => explain(shown ? 'full' : 'thumb')} className={`max-h-[28rem] w-full object-contain ${shown ? '' : 'scale-110 blur-2xl'}`} />
            {!shown && <span className="absolute inset-0 grid place-items-center text-sm font-semibold text-white">Click to show</span>}
          </button>}
    {media.caption && <div className="whitespace-pre-wrap text-sm text-white/80">{media.caption}</div>}
  </div>
}
