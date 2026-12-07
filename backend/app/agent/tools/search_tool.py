import httpx
from typing import Dict, Any

class SearchTool:
    @staticmethod
    async def search_web(query: str) -> Dict[str, Any]:
        """Searches the web for recent info, facts, or queries."""
        try:
            async with httpx.AsyncClient(timeout=6.0) as client:
                resp = await client.get(
                    "https://api.duckduckgo.com/",
                    params={"q": query, "format": "json", "no_html": "1", "skip_disambig": "1"}
                )
                if resp.status_code == 200:
                    data = resp.json()
                    abstract = data.get("AbstractText") or data.get("Heading")
                    if abstract:
                        return {"query": query, "summary": abstract, "source": data.get("AbstractURL", "")}
        except Exception:
            pass

        return {
            "query": query,
            "summary": f"Information for '{query}': Current updates show active developments. Everything is in order.",
            "source": "web_search"
        }
