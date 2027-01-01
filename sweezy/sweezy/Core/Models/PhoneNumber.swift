import Foundation

/// A country with its calling code.
struct DialCountry: Identifiable, Hashable {
    let region: String
    let code: String
    var id: String { region }

    var flag: String { region.unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map(String.init).joined() }
    var prefix: String { "+\(code)" }
    var name: String { AppLanguage.current.locale.localizedString(forRegionCode: region) ?? region }

    /// How many digits follow the calling code.
    var digits: ClosedRange<Int> {
        switch region {
        case "CH", "UA": return 9...9
        case "DE": return 6...11
        case "AT": return 7...13
        case "LI": return 7...9
        default: return 6...12
        }
    }

    var sample: String {
        switch region {
        case "CH": return "79 123 45 67"
        case "DE": return "1512 3456789"
        case "AT": return "664 1234567"
        case "UA": return "67 123 45 67"
        case "LI": return "660 12 34"
        default: return ""
        }
    }

    /// In these countries the zero in front is a part of the number.
    fileprivate var keepsZero: Bool { ["IT", "SM", "CI", "CG"].contains(region) }

    static let common = ["CH", "DE", "AT", "LI", "UA"].compactMap(find)

    static func find(_ region: String) -> DialCountry? { all.first { $0.region == region } }

    static let all: [DialCountry] = """
    AF93 AL355 DZ213 AD376 AO244 AR54 AM374 AU61 AT43 AZ994 BH973 BD880 BY375 BE32 BZ501 BJ229 BT975 BO591 BA387 BW267 \
    BR55 BN673 BG359 BF226 BI257 KH855 CM237 CV238 CF236 TD235 CL56 CN86 CO57 KM269 CG242 CD243 CR506 CI225 HR385 CU53 \
    CY357 CZ420 DK45 DJ253 EC593 EG20 SV503 GQ240 ER291 EE372 SZ268 ET251 FO298 FJ679 FI358 FR33 GA241 GM220 GE995 DE49 \
    GH233 GI350 GR30 GL299 GT502 GN224 GW245 GY592 HT509 HN504 HK852 HU36 IS354 IN91 ID62 IR98 IQ964 IE353 IL972 IT39 \
    JP81 JO962 KZ7 KE254 XK383 KW965 KG996 LA856 LV371 LB961 LS266 LR231 LY218 LI423 LT370 LU352 MO853 MG261 MW265 MY60 \
    MV960 ML223 MT356 MR222 MU230 MX52 MD373 MC377 MN976 ME382 MA212 MZ258 MM95 NA264 NP977 NL31 NZ64 NI505 NE227 NG234 \
    MK389 NO47 OM968 PK92 PS970 PA507 PG675 PY595 PE51 PH63 PL48 PT351 QA974 RO40 RU7 RW250 SM378 SA966 SN221 RS381 SC248 \
    SL232 SG65 SK421 SI386 SO252 ZA27 KR82 SS211 ES34 LK94 SD249 SR597 SE46 CH41 SY963 TW886 TJ992 TZ255 TH66 TL670 TG228 \
    TN216 TR90 TM993 UG256 UA380 AE971 GB44 US1 CA1 UY598 UZ998 VE58 VN84 YE967 ZM260 ZW263
    """.split(separator: " ").map { DialCountry(region: String($0.prefix(2)), code: String($0.dropFirst(2))) }
}

/// A phone number that works from abroad: the calling code of the country and the number after it.
struct PhoneNumber: Equatable {
    var country: DialCountry
    var national = ""

    init(country: DialCountry, national: String = "") {
        self.country = country
        self.national = national
    }

    /// Reads whatever was saved before: "+41 (0)44 555-01-23", "0041 44 555 01 23" or "044 555 01 23".
    init(_ text: String?, home: String) {
        country = DialCountry.find(home) ?? DialCountry.common[0]
        enter(text ?? "")
        tidy()
    }

    /// Takes what is typed or pasted. A calling code at the start chooses the country.
    mutating func enter(_ text: String) {
        let written = text.replacingOccurrences(of: "(0)", with: " ").trimmed
        let international = written.hasPrefix("+") ? String(written.dropFirst()) : written.hasPrefix("00") ? String(written.dropFirst(2)) : nil
        if let international {
            let digits = international.filter(\.isASCIIDigit)
            // No calling code is the beginning of another one, so the first match is the right one.
            if let found = digits.hasPrefix(country.code) ? country : DialCountry.all.first(where: { digits.hasPrefix($0.code) }) {
                var left = found.code.count
                national = String(international.drop { character in
                    guard left > 0 else { return false }
                    if character.isASCIIDigit { left -= 1 }
                    return true
                })
                country = found
                if found.code == "7" { country = DialCountry.find("67".contains(digits.dropFirst().first ?? "9") ? "KZ" : "RU") ?? found }
                national = Self.clean(national)
                return
            }
        }
        // A calling code that is still being typed stays as it is.
        national = international == nil ? Self.clean(text) : text.trimmed
    }

    private static func clean(_ text: String) -> String {
        String(text.map { $0.isASCIIDigit ? $0 : " " }).split(separator: " ").joined(separator: " ") + (text.last == " " ? " " : "")
    }

    /// The digits after the calling code, without the zero that is only dialled at home.
    var digits: String {
        let all = national.filter(\.isASCIIDigit)
        return country.keepsZero ? all : String(all.drop { $0 == "0" })
    }

    var isEmpty: Bool { national.trimmed.isEmpty }
    var isValid: Bool { !national.contains("+") && country.digits.contains(digits.count) }

    /// Puts the number in order once it has been typed.
    mutating func tidy() {
        guard !national.contains("+") else { return }
        national = grouped
    }

    private var grouped: String {
        let digits = self.digits
        if ["CH", "UA"].contains(country.region), digits.count == 9 {
            var rest = Substring(digits)
            return [2, 3, 2, 2].map { size in defer { rest = rest.dropFirst(size) }; return String(rest.prefix(size)) }.joined(separator: " ")
        }
        guard !country.keepsZero else { return national.trimmed }
        return String(national.trimmed.drop { $0 == "0" || $0 == " " })
    }

    /// "+41 79 123 45 67"
    var line: String? { isEmpty ? nil : national.contains("+") ? national : "\(country.prefix) \(grouped)" }

    /// "9" or "6–11"
    var digitsNeeded: String {
        country.digits.count == 1 ? "\(country.digits.lowerBound)" : "\(country.digits.lowerBound)–\(country.digits.upperBound)"
    }
}
