"""Country-specific German for AI writing: Swiss German drops ß, Germany and Austria keep it."""

COUNTRY_NAMES = {"CH": "Switzerland", "DE": "Germany", "AT": "Austria"}


def normalize_country(code: str | None) -> str:
    code = (code or "CH").strip().upper()
    return code if code in COUNTRY_NAMES else "CH"


def country_name(code: str | None) -> str:
    return COUNTRY_NAMES[normalize_country(code)]


def german_conventions(code: str | None) -> str:
    """How German text has to be spelled for employers and offices in the user's country."""
    country = normalize_country(code)
    if country == "DE":
        return "standard German as written in Germany (de-DE), with ß wherever German spelling uses it"
    if country == "AT":
        return ("Austrian Standard German (de-AT), with ß wherever German spelling uses it "
                "and the Austrian terms usual in job applications")
    return "Swiss Standard German (de-CH): always ss, never ß"


def german_closing(code: str | None) -> str:
    return "Freundliche Grüsse" if normalize_country(code) == "CH" else "Mit freundlichen Grüßen"
