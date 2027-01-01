"use server"
import { NextRequest, NextResponse } from "next/server"
import { cookies } from "next/headers"

async function forward(method: "PATCH" | "DELETE", id: string, body?: string) {
  const token = (await cookies()).get("access_token")?.value || ""
  const base = process.env.NEXT_PUBLIC_API_URL || "https://sweezy-api.onrender.com/api/v1"
  const res = await fetch(`${base}/admin/events/${encodeURIComponent(id)}/promote`, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    body,
  })
  const text = await res.text()
  return new NextResponse(text, { status: res.status, headers: { "Content-Type": res.headers.get("Content-Type") || "application/json" } })
}

export async function PATCH(req: NextRequest, props: { params: Promise<{ id: string }> }) {
  const { id } = await props.params
  return forward("PATCH", id, await req.text())
}

export async function DELETE(_req: NextRequest, props: { params: Promise<{ id: string }> }) {
  const { id } = await props.params
  return forward("DELETE", id)
}
