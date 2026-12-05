"""Run the Week 10 backend on its own:
    uvicorn w10_server:app --host 0.0.0.0 --port 8000
Or add it to your existing running-system backend:
    from w10_router import router as w10_router
    app.include_router(w10_router)
"""
from fastapi import FastAPI
from w10_router import router

app = FastAPI(title="MCS4302 Week 10 lab")
app.include_router(router)
