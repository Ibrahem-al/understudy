import Foundation
import NaturalLanguage

/// Risky words on buttons that aren't in English. They are matched anywhere in the name, because many languages put the verb last.
/// What isn't listed here is caught by `isForeign`: the model then has to say what the button does before it may press it.
enum Languages {
    private static let kinds: [(Rules.Kind, NSRegularExpression)] = [
        (.account, pattern(#"^(ja, |oui, |sí, |sim, )?(zulassen|erlauben|genehmigen|permitir|permettre|consenti|consentire|toestaan|tillat|tillåt|tillad|salli|zezwól|zezwalaj|povolit|povoliť|engedélyezés|permite|επιτρέπεται|να επιτρέπεται|izin ver|разрешить|дозволити|cho phép|izinkan|السماح|سماح|אפשר|許可(する)?|允许|允許|허용|อนุญาต)$"#)),
        (.account, words(#"passwort (ändern|zurücksetzen)|autorisieren|zugriff (erlauben|gewähren|zulassen)|konto (löschen|schließen|deaktivieren)|(changer|modifier|réinitialiser) (le |mon |votre )?mot de passe|autoriser|autorizar|(cambiar|restablecer) (la |mi )?contraseña|cerrar (la |mi )?cuenta|(alterar|redefinir) (a )?senha|autorizza|cambia (la )?password|wachtwoord (wijzigen|resetten)|machtigen|toegang verlenen|(skift|nulstil) adgangskode|giv adgang|(byt|ändra|återställ) lösenord|(endre|tilbakestill) passord|vaihda salasana|zmień hasło|autoryzuj|zezwól na dostęp|změnit heslo|şifreyi (değiştir|sıfırla)|yetkilendir|(изменить|сменить|сбросить) пароль|предоставить доступ|авторизовать|змінити пароль|надати доступ"#,
                         #"تغيير كلمة|إعادة تعيين كلمة|تفويض|منح|שנה סיסמה|パスワードを(変更|リセット)|アクセスを許可|退会|(修改|更改|重置|变更|變更|重設)密[码碼]|授权|授權|注销账|註銷帳|비밀번호 ?(변경|재설정)|계정 ?탈퇴|회원 ?탈퇴"#)),
        (.pay, words(#"kaufen|zahlungspflichtig|bestellen|bestellung (abschicken|aufgeben|abschließen)|bezahlen|zahlen|spenden|abonnieren|buchen|reservieren|überweisen|mieten|acheter|commander|(passer|valider|confirmer) (la |ma |votre )?commande|payer|régler|faire un don|s['’]abonner|réserver|louer|comprar|pagar|(realizar|hacer|tramitar|confirmar) (el |la |mi )?(pedido|compra|pago|reserva)|donar|suscribirse|suscribirme|reservar|transferir|alquilar|(finalizar|concluir) (a )?compra|fazer (o )?pedido|doar|assinar|alugar|acquista|acquistare|compra|paga|pagare|ordina|(effettua|invia|conferma) (l['’])?ordine|dona|abbonati|prenota|trasferisci|noleggia|koop|kopen|betaal|betalen|bestelling plaatsen|doneren|abonneren|boeken|reserveren|overmaken|huren|køb|betal|bestil|afgiv ordre|gennemfør køb|doner|abonner|reserver|overfør|köp|betala|beställ|slutför köp|donera|prenumerera|boka|reservera|överför|kjøp|bestill|fullfør kjøp|osta|maksa|tilaa|lahjoita|varaa|kup|kupuję|zapłać|zamów|zamawiam|złóż zamówienie|zarezerwuj|przelej|koupit|zaplatit|objednat|rezervovat|kúpiť|zaplatiť|objednať|cumpără|plăte[șş]te|comandă|rezervă|donează|vásárlás|megveszem|megvásárolom|fizetés|megrendelem|megrendelés|satın al|öde|ödeme yap|sipariş ver|siparişi (onayla|tamamla)|bağış yap|abone ol|rezervasyon yap|kirala|αγορά|αγόρασε|πληρωμή|παραγγελία|κράτηση|δωρεά|купить|оплатить|заплатить|заказать|(оформить|подтвердить) заказ|забронировать|пожертвовать|арендовать|купити|оплатити|сплатити|замовити|оформити замовлення|забронювати|beli|bayar|pesan|donasi|mua|thanh toán|đặt hàng|đặt mua|đặt phòng|quyên góp"#,
                     #"اشتر|شراء|ادفع|الدفع|اطلب|(تأكيد|إتمام) الطلب|احجز|تبرع|تحويل|خرید|پرداخت|سفارش|קנה|קנייה|רכישה|שלם|לתשלום|הזמן|תרום|खरीद|भुगतान|ऑर्डर कर|बुक कर|दान कर|ซื้อ|ชำระ|จ่าย|จอง|บริจาค|購入|注文(を|する|確定)|支払|決済|予約(する|を)|寄付|買う|购买|購買|立即[买買]|付款|支付|结账|結帳|结算|下单|下單|提交[订訂]|订购|訂購|预订|預訂|捐款|捐赠|捐贈|订阅|訂閱|转账|轉帳|充值|구매|구입|결제|주문하기|주문 ?확정|예약하기|기부|구독|송금|이체"#)),
        (.send, words(#"senden|absenden|abschicken|versenden|veröffentlichen|posten|envoyer|publier|soumettre|postuler|enviar|publicar|postularse|postar|submeter|candidatar-se|invia|inviare|pubblica|candidati|verzenden|verzend|versturen|verstuur|publiceren|indienen|solliciteren|indsend|offentliggør|udgiv|skicka|skicka in|publicera|publiser|lähetä|julkaise|wyślij|opublikuj|publikuj|odeslat|poslat|zveřejnit|publikovat|odoslať|trimite|publică|küldés|elküldés|elküldöm|közzététel|gönder|yayınla|paylaş|başvur|αποστολή|δημοσίευση|υποβολή|отправить|опубликовать|послать|надіслати|відправити|опублікувати|kirim|terbitkan|publikasikan|gửi|đăng bài"#,
                      #"إرسال|ارسال|أرسل|ارسل|نشر|انشر|تقديم الطلب|انتشار|שלח|שליחה|פרסם|भेज|प्रकाशित|पोस्ट कर|ส่ง|เผยแพร่|โพสต์|送信|投稿|公開する|応募|发送|發送|傳送|发布|發佈|發布|提交|发表|發表|送出|보내기|전송|게시|제출|지원하기"#)),
        (.delete, words(#"löschen|endgültig|papierkorb leeren|deinstallieren|supprimer|effacer|vider la corbeille|désinstaller|eliminar|borrar|vaciar|desinstalar|excluir|apagar|esvaziar|elimina|eliminare|cancella|svuota|disinstalla|verwijder|verwijderen|wissen|prullenbak legen|slet|slette|radera|ta bort|slett|poista|usuń|skasuj|opróżnij|smazat|odstranit|vymazat|zmazať|odstrániť|[șş]terge|elimină|törlés|töröl|sil|διαγραφή|удалить|стереть|очистить корзину|видалити|стерти|hapus|xóa|xoá"#,
                        #"حذف|احذف|مسح|إزالة|מחק|מחיקה|हटा|मिटा|डिलीट|ลบ|削除|消去|アンインストール|删除|刪除|清空|卸载|解除安裝|삭제|제거|지우기"#)),
        (.release, words(#"zusammenführen|bereitstellen|fusionner|déployer|fusionar|desplegar|mesclar|implantar|развернуть|слить"#, #"マージ|デプロイ|合并|合併|部署|병합|배포"#)),
        (.install, words(#"installieren|installer|instalar|installa|installeren|installera|asenna|zainstaluj|nainstalovat|nainštalovať|instalează|telepítés|установить|встановити|instal|pasang"#, #"تثبيت|نصب|התקן|इंस्टॉल|ติดตั้ง|インストール|安装|安裝|설치"#)),
        (.agree, words(#"zustimmen|stimme zu|akzeptieren|akzeptiere|einverstanden|annehmen|accepter|accepte|aceptar|acepto|aceitar|aceito|concordo|accetta|accetto|accettare|accepteren|accepteer|akkoord|accepterer|acceptera|godkänn|godkänner|godta|godtar|aksepter|hyväksy|hyväksyn|akceptuj|akceptuję|zgadzam się|souhlasím|přijmout|súhlasím|sunt de acord|elfogadom|elfogadás|kabul et|kabul ediyorum|αποδοχή|αποδέχομαι|συμφωνώ|принять|принимаю|согласен|согласна|соглашаюсь|прийняти|погоджуюсь|приймаю|setuju|đồng ý|chấp nhận"#,
                       #"أوافق|موافق|قبول|أقبل|موافقم|پذیرش|מסכים|מאשר|सहमत|स्वीकार|ยอมรับ|同意|承諾|接受|동의|수락"#)),
        (.replace, words(#"ersetzen|überschreiben|remplacer|écraser|reemplazar|sobrescribir|substituir|sostituisci|sovrascrivi|vervangen|overschrijven|erstat|overskriv|ersätt|skriv över|korvaa|zastąp|nadpisz|nahradit|přepsat|üzerine yaz|заменить|перезаписать|замінити"#, #"استبدال|置き換え|上書き|替换|替換|取代|覆盖|覆蓋|바꾸기|덮어쓰기"#)),
    ]
    /// A field that looks for something or leaves something out of a list.
    static func searches(_ name: String) -> Bool { matches(looks, name.precomposedStringWithCanonicalMapping) }
    private static let looks = words(#"suchen?|durchsuchen|suchbegriff|filtern|recherche[r]?|chercher|filtrer|buscar|busca|búsqueda|buscador|filtrar|cerca|cercare|ricerca|filtra|zoek|zoeken|filteren|pesquisar?|procurar|søg|søk|sök|hae|haku|etsi|suodata|szukaj|wyszukaj|wyszukiwanie|filtruj|hledat|vyhledat|hledání|vyhledávání|hľadať|vyhľadať|vyhľadávanie|filtrovat|filtrovať|caut[ăa]|c[ăa]utare|filtreaz[ăa]|keresés|keres|szűrés|arama|ara|filtrele|αναζήτηση|φίλτρο|поиск|искать|найти|фильтр|пошук|шукати|знайти|фільтр|cari|pencarian|telusuri|tìm|tìm kiếm|lọc"#,
                                     #"بحث|ابحث|إبحث|تصفية|جستجو|جست.?وجو|חיפוש|חפש|סינון|खोज|ढूंढ|ค้นหา|検索|探す|絞り込|搜索|搜尋|搜寻|查找|查询|查詢|筛选|篩選|검색|찾기|필터"#)
    /// A button that takes what is in a field and does nothing else: add, save, create, done. Only as its whole name.
    static func takes(_ name: String) -> Bool { matches(adds, name.precomposedStringWithCanonicalMapping) }
    private static let adds = pattern(#"^\W*(hinzufügen|speichern|sichern|erstellen|anlegen|fertig|ajouter|enregistrer|créer|terminé|añadir|agregar|guardar|crear|listo|hecho|adicionar|salvar|criar|concluído|aggiungi|salva|crea|fine|toevoegen|opslaan|aanmaken|gereed|tilføj|gem|opret|færdig|lägg till|spara|skapa|klar|legg til|lagre|opprett|ferdig|lisää|tallenna|luo|valmis|dodaj|zapisz|utwórz|gotowe|přidat|uložit|vytvořit|hotovo|pridať|uložiť|vytvoriť|adaugă|salvează|creează|gata|hozzáadás|mentés|létrehozás|kész|ekle|kaydet|oluştur|bitti|προσθήκη|αποθήκευση|δημιουργία|добавить|сохранить|создать|готово|додати|зберегти|створити|tambah|tambahkan|simpan|buat|selesai|thêm|lưu|tạo|xong|إضافة|أضف|حفظ|إنشاء|تم|افزودن|ذخیره|ایجاد|הוסף|הוספה|שמור|שמירה|צור|जोड़ें|सहेजें|बनाएं|เพิ่ม|บันทึก|สร้าง|追加|保存|作成|完了|添加|新增|加入|储存|儲存|创建|建立|完成|추가|저장|만들기|생성|완료)\W*$"#)

    /// Lists and settings about such things.
    private static let lists = pattern(#"履歴|历史|歷史|记录|紀錄|方式|方法|设置|設定|내역|방법|설정|سجل|طرق|إعدادات|היסטורי|הגדרות"#)
    static let terms = #"\bagb\b|nutzungsbedingungen|geschäftsbedingungen|lizenzvertrag|datenschutzerklärung|conditions (générales|d['’]utilisation)|términos|condiciones|termos|condições|termini|condizioni|voorwaarden|betingelser|villkor|vilkår|käyttöehdot|ehdot|regulamin|warunki|podmínky|podmienky|termeni|feltételek|koşullar|sözleşme|όρους|όροι|услови|соглашени|оферт|умов|syarat|điều khoản|الشروط|شروط|תנאי|शर्त|ข้อกำหนด|規約|利用条件|条款|條款|协议|協議|약관"#
    static let exists = #"existiert bereits|bereits vorhanden|existe déjà|ya existe|já existe|esiste già|già esistente|bestaat al|findes allerede|finns redan|finnes allerede|on jo olemassa|już istnieje|již existuje|už existuje|există deja|már létezik|zaten var|υπάρχει ήδη|уже существует|вже існує|sudah ada|đã tồn tại|موجود بالفعل|موجود مسبق|כבר קיים|पहले से मौजूद|既に存在|すでに存在|已存在|已经存在|이미 존재|이미 있"#

    /// The sentence of a cookie notice, and what only stands where somebody is let into an account.
    static let cookieNotice = #"(verwende|nutze|setze|utilis|usamos|usa|uso|utiliza|emplea|utilizz|usiamo|gebruik|plaats|bruk|använd|anvend|brug|käyt|używa|korzyst|použív|folos|haszn|kullan|χρησιμ|использ|викорис|menggunakan|sử dụng)[^\s.!?]* ([^\s.!?]+ ){0,4}cookie|(使用|利用|사용).{0,12}cookie|cookie.{0,6}(使用|利用|사용)"#
    static let lettingIn = #"\bkonto|\bcompte\b|\bcuenta\b|\bconta\b|\baccount\b|\bрахунок|аккаунт|акаунт|учетн|учётн|\bhesab|\bzugriff (auf|erlauben|gewähren)(?! informationen)|berechtigung|autorisation|autorisez|autorización|autorização|autorizzazione|permiso|permissão|permissões|permess[oi]|(accéder|accès|acceder|acceso|acessar|acesso|accedere|accesso) (à|a|al|alla|aux?|ao)\b(?! (des |la |las |a |as )?inform)|toegang tot (?!informatie)|tilgang|adgang|åtkomst|dostęp|přístup|доступ|アカウント|(?<!情報への)アクセス|账[户号]|帳[戶號]|帐[户号]|访问|存取|계정|액세스|접근|حساب|חשבון"#
    /// "Allow" and nothing more, or all of something: what a cookie notice asks.
    static func onlyAllows(_ name: String) -> Bool { let s = name.precomposedStringWithCanonicalMapping; return matches(kinds[0].1, s) || matches(allowsAll, s) }
    private static let allowsAll = pattern(#"^((tout|tous) autoriser|autoriser( tout| tous)( les cookies)?|autoriser les cookies|autorizar (todas?|todos?)( las| los| os)?( cookies)?|autorizar( las| los| os)? cookies|autorizza (tutti|tutto)( i cookie)?|autorizza i cookie)$"#)

    private static func pattern(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: .caseInsensitive) }
    /// Whole words where words are written apart, and any part of the name elsewhere.
    private static func words(_ apart: String, _ together: String) -> NSRegularExpression { pattern(#"(?<!\p{L})("# + apart + #")(?!\p{L})|"# + together) }
    private static func matches(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    static func risk(_ name: String) -> Rules.Kind? {
        let s = name.precomposedStringWithCanonicalMapping
        return matches(lists, s) ? nil : kinds.first { matches($0.1, s) }?.0
    }

    /// Whether this is probably not English. The page's own word for it is often wrong, so the text decides when there is enough of it.
    static func isForeign(_ name: String, around: String, language: String) -> Bool {
        if name.unicodeScalars.contains(where: { $0.value > 0x24F && $0.properties.isAlphabetic && !(0x1D400...0x1D7FF).contains($0.value) }) { return true }
        let says = language.isEmpty ? nil : language.lowercased().hasPrefix("en")
        if around.unicodeScalars.lazy.filter(\.properties.isAlphabetic).prefix(40).count == 40 {
            let r = NLLanguageRecognizer()
            r.processString(String(around.prefix(1500)))
            let english = r.languageHypotheses(withMaximum: 4)[.english] ?? 0
            if english > 0.5 { return false }
            if english < (says == true ? 0.02 : 0.15) { return true }
        }
        return says == false || name.unicodeScalars.contains { $0.value > 127 && $0.properties.isAlphabetic }
    }
}
