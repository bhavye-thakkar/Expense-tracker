from fastapi.testclient import TestClient

from app import main


def test_health_is_public_and_ok():
    r = TestClient(main.app).get("/health")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_health_says_which_commit_render_runs(monkeypatch):
    monkeypatch.setenv("RENDER_GIT_COMMIT", "0113ecb5d1f7")
    assert TestClient(main.app).get("/health").json() == {"status": "ok", "commit": "0113ecb"}


def test_keep_awake_pings_health(monkeypatch):
    """The loop sleeps 48s, then GETs <public url>/health; one failed ping must not kill the loop."""
    calls = []

    class Stop(BaseException):  # not an Exception, so the loop's error handler can't swallow it
        pass

    def fake_urlopen(url, timeout):
        calls.append(url)
        if len(calls) == 1:
            raise OSError("network blip")  # first ping fails: loop must keep going
        raise Stop  # second ping: end the test

    sleeps = []
    monkeypatch.setattr(main.time, "sleep", lambda s: sleeps.append(s))
    monkeypatch.setattr(main.urllib.request, "urlopen", fake_urlopen)
    try:
        main._keep_awake("https://example.onrender.com")
    except Stop:
        pass
    assert calls == ["https://example.onrender.com/health"] * 2
    assert sleeps == [48, 48]
