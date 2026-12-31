import Foundation

/// 화면에 보이는 문구를 맥의 언어에 맞춰 돌려준다. 한국어 문장을 그대로 키로 쓰고,
/// 영어 번역은 Resources/en.lproj/Localizable.strings에 있다. 번역이 없으면 한국어를 그대로 쓴다.
/// 로그(AppLog)와 UserDefaults 값은 이것을 거치지 않는다.
func L(_ korean: String) -> String {
    Bundle.main.localizedString(forKey: korean, value: korean, table: nil)
}

/// 값이 들어가는 문구. 키는 %@, %ld 같은 서식 문자열이고, 순서가 바뀌는 언어를 위해 %1$@처럼 번호를 붙여도 된다.
func L(_ korean: String, _ arguments: CVarArg...) -> String {
    String(format: L(korean), arguments: arguments)
}
