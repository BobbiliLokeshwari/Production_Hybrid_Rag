# Document Assistant

Ask questions about your own documents and get answers with citations. Upload PDFs or text files,
and Document Assistant finds the most relevant passages using **hybrid search** (keyword + meaning),
then answers with the Gemini API.

It comes as a **web app** (with sign-in) and a **command-line chat**, and ships as one Docker image
that runs on an Azure VM behind HTTPS.

---

## Features

- **Hybrid search**: BM25 (keyword) and FAISS (meaning) results merged with Reciprocal Rank Fusion (RRF)
- **Reranker**: re-scores the top results with Gemini embeddings before answering
- **Answers with citations**: each sentence links to the passage it came from
- **Web app**: upload and manage documents, ask questions, tune settings; dark theme
- **Sign-in**: username and password required for the whole app
- **Conversation memory**: remembers the last few questions for follow-ups
- **Query cache**: repeated questions are answered from cache instead of calling Gemini again
- **Saved indexes**: documents are indexed once and reloaded on restart

---

## How it works

```
PDF / TXT files
      │
      ▼
Split into passages (512 tokens, 64 overlap)
      │
      ├──► FAISS index  (Gemini embeddings, 3072 dims)   "what does it mean?"
      └──► BM25 index   (keywords)                       "which words match?"
                │
                ▼
        Merge both lists (RRF)
                │
                ▼
        Rerank (Gemini embeddings)
                │
                ▼
        Gemini answers  ◄──  conversation memory + query cache
                │
                ▼
        Web app / CLI
```

1. **Keyword search**: BM25 scores passages by matching words and returns the top 10.
2. **Meaning search**: the question is embedded with Gemini and FAISS returns the 10 closest passages.
3. **Merge**: both lists are combined with Reciprocal Rank Fusion: `score(d) = Σ 1 / (k + rank(d))`, `k = 60`.
4. **Rerank**: the merged results are re-scored and the best 5 are sent to Gemini with the question.

---

## Run it on your computer

You need a Gemini API key: get one free at [aistudio.google.com/apikey](https://aistudio.google.com/apikey).

### Option A: Docker (easiest)

Needs only [Docker Desktop](https://www.docker.com/products/docker-desktop/).

1. Create a file called `.env` with:
   ```
   GEMINI_API_KEY=paste-your-gemini-key-here
   KB_LOGIN_USER=me
   KB_LOGIN_PASSWORD=choose-a-long-password
   ```
2. Build and start:
   ```bash
   docker build -t document-assistant .
   docker run -d --name document-assistant -p 127.0.0.1:8000:8000 --env-file .env \
     -v document-assistant-data:/data document-assistant
   ```
3. Open http://localhost:8000, sign in with the username and password from step 1, and upload documents.

Your documents are kept in the `document-assistant-data` volume, so they survive restarts.

> Slow network inside Docker (VPN)? See "Slow network" in [deploy/README.md](deploy/README.md).

### Option B: From source (for development)

Needs Python 3.11+ and Node.js 22+.

```bash
python -m venv .venv
.venv/bin/pip install -r requirements.txt -r requirements-server.txt   # Windows: .venv\Scripts\pip
echo "GEMINI_API_KEY=<your_api_key>" > .env

# Web app: builds the UI, then serves it on http://127.0.0.1:8000
./run.sh
# Windows: (cd web && npm install && npm run build), then
#          .venv\Scripts\python -m uvicorn server.app:app --host 127.0.0.1 --port 8000
```

Locally the sign-in is optional: it's only required when `KB_LOGIN_USER` and `KB_LOGIN_PASSWORD` are set.

### Command-line chat

```bash
python main.py                      # index files/ and start chatting
python main.py doc1.pdf doc2.txt    # index specific files
python main.py --force-reindex      # rebuild the index
python main.py --no-reranker        # skip the reranker
python main.py --compare            # answer every question with and without the reranker
```

In the chat: `clear` (forget the conversation), `cache` (cache stats), `compare <question>`,
`reranker on` / `reranker off`, `quit`.

---

## Deployment

```
git push (main) ──► GitHub Actions builds the Docker image ──► ghcr.io
                                                                  │
                                    Azure VM: docker compose pull & up
                                                                  ▼
            Browser ──HTTPS──► Caddy (:443, automatic certificate) ──► app (:8000, private)
```

- Every push to `main` builds the image and publishes it to
  `ghcr.io/bobbililokeshwari/production_hybrid_rag:main` (`.github/workflows/build-image.yml`).
- On the VM, `/opt/kb` holds `docker-compose.yml`, `Caddyfile` and `app.env` (secrets, root-only).
- **Caddy** gets a free Let's Encrypt HTTPS certificate for the VM's `sslip.io` address and forwards
  requests to the app. The app itself is never exposed directly.
- The app runs as a non-root user and refuses to start without a username and password.

**Update the live app after pushing a change:**

```bash
az login
az account set --subscription "<your-subscription>"
az ssh vm --ip <VM_IP>
cd /opt/kb && sudo docker compose pull && sudo docker compose up -d
```

Full setup steps (first-time VM setup, logs, troubleshooting) are in [deploy/README.md](deploy/README.md).

---

## Settings

Set these as environment variables (in `.env` locally, or `app.env` on the VM):

| Variable | Required | What it does |
|---|---|---|
| `GEMINI_API_KEY` | Yes | Gemini API key |
| `KB_LOGIN_USER` | In Docker | Sign-in username |
| `KB_LOGIN_PASSWORD` | In Docker | Sign-in password |
| `DOMAIN` | On the VM | Address Caddy gets a certificate for, e.g. `1-2-3-4.sslip.io` for IP 1.2.3.4 |
| `KB_DATA_DIR` | No | Where documents, indexes and cache are stored (default: project folder; `/data` in Docker) |

Search and model defaults are in `config.py`, and most can be changed in the web app's **Settings** page:

| Setting | Default | Meaning |
|---|---|---|
| `llm_model` | `gemini-3.8-flash` | Model that writes the answers |
| `embedding_model` | `gemini-embedding-001` | Model that turns text into vectors |
| `chunk_size` / `chunk_overlap` | `512` / `64` | Passage size and overlap, in tokens |
| `top_k_dense` / `top_k_sparse` | `10` / `10` | Results from FAISS / BM25 |
| `top_k_hybrid` / `top_k_final` | `10` / `5` | Results after merging / after reranking |
| `rrf_k` | `60` | RRF constant |
| `memory_window` | `6` | Conversation turns remembered |
| `cache_ttl` | `3600` | Seconds a cached answer is kept |

---

## Project structure

```
.
├── core/                    # Search building blocks
│   ├── document_processor.py    # read PDFs/text, split into passages
│   ├── embeddings.py            # Gemini embeddings
│   ├── vector_store.py          # FAISS index
│   ├── bm25_store.py            # BM25 index
│   ├── hybrid_search.py         # RRF merge
│   ├── reranker.py              # rerank with Gemini embeddings
│   ├── cache.py                 # query cache
│   └── memory.py                # conversation memory
├── rag/pipeline.py          # CLI pipeline that ties it together
├── server/                  # Web app API (FastAPI): sign-in, documents, questions, settings
├── web/                     # Web app UI (React + Vite)
├── deploy/                  # VM setup: docker-compose.yml, Caddyfile, app.env.example, README
├── .github/workflows/       # Builds and publishes the Docker image
├── Dockerfile
├── config.py                # Default settings
├── main.py                  # CLI entry point
├── run.sh                   # Start the web app locally
├── requirements.txt         # Search/RAG packages
└── requirements-server.txt  # Web server packages
```

Never commit `.env` or `app.env`: they hold your API key and password and are listed in `.gitignore`.
