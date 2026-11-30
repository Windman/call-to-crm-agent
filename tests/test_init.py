import pytest

from call_to_crm_agent import business_timezone
from call_to_crm_agent.hubspot import DEFAULT_TIMEZONE


def test_business_timezone_defaults_to_tbilisi(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.delenv("BUSINESS_TIMEZONE", raising=False)
    assert business_timezone() == DEFAULT_TIMEZONE


def test_business_timezone_typo_is_runtime_error(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("BUSINESS_TIMEZONE", "Asia/Tbilsi")
    with pytest.raises(RuntimeError, match="Unknown BUSINESS_TIMEZONE"):
        business_timezone()
