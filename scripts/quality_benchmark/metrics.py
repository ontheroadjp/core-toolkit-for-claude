def tokens(usage: dict) -> dict:
    total = usage.get("input_tokens")
    cached = usage.get("cached_input_tokens")
    return dict(raw_input=total, input=None if cached is None or total is None else total-cached,
                cache_read=cached, cache_write=None, output=usage.get("output_tokens"),
                warnings=usage.get("warnings", []),
                cost=None)
