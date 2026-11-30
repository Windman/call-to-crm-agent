# Call-to-CRM Agent — UI

A single Next.js page (React, TypeScript, Tailwind) that sends a transcript to the agent API and shows each tool call as it happens (`POST /runs/stream`, server-sent events).

```bash
npm install
npm run dev
```

Open http://localhost:3000. The API must be running on http://127.0.0.1:8000 — see [Run the API](../README.md#run-the-api) in the main README.
