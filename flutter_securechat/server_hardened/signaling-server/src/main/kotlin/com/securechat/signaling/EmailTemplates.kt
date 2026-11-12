package com.securechat.signaling

import java.time.Year

/**
 * ELÇİM e-postalarinin ortak govdesi ve Turkce bicimi (QA 2026-10-13 T9).
 *
 * Uc kod amaci ve "yeni cihazda kurtarildi" bildirimi ayni sablonu kullanir;
 * yalniz baslik ile govde degisir. Sablon e-posta istemcilerine gore yazildi:
 * tablo duzeni, satir ici stiller, 600 piksel genislik. Gmail <head> icindeki
 * <style> blogunu kirpabildigi icin her kritik renk satir icinde de verilir;
 * <style> yalniz koyu tema ve dar ekran duzeltmelerini tasir. Outlook masaustu
 * border-radius'u yok sayar, kutular orada koseli gorunur.
 *
 * Govdeye giren tek disaridan gelen deger koddur ve yalniz rakamlari alinir;
 * basliklar ile metinler sabittir, bu yuzden ayrica kacis gerekmez.
 */
internal object EmailTemplates {

    private const val BRAND = "ELÇİM"
    private const val SITE = "https://elcim.com.tr"
    private const val LOGO_URL = "$SITE/logo.png"
    private const val PRIVACY_URL = "$SITE/privacy.html"
    private const val TERMS_URL = "$SITE/terms.html"
    private const val SUPPORT_MAIL = "iletisim@elcim.com.tr"

    private const val FONT =
        "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif"
    private const val MONO =
        "'SFMono-Regular',Menlo,Consolas,'Liberation Mono','Courier New',monospace"

    private const val EXPIRY_NOTE =
        "Bu kod 10 dakika içinde sona erer. Bu isteği siz yapmadıysanız bu e-postayı görmezden gelin."

    enum class Purpose(val subject: String, val heading: String, val intro: String) {
        REGISTRATION(
            subject = "ELÇİM — Doğrulama Kodu",
            heading = "Doğrulama Kodunuz",
            intro = "Hesabınızı doğrulamak için aşağıdaki kodu kullanın:",
        ),
        ACCOUNT_RECOVERY(
            subject = "ELÇİM — Hesap Kurtarma Kodu",
            heading = "Hesap Kurtarma",
            intro = "Hesabınıza yeniden giriş yapmak için aşağıdaki kodu kullanın:",
        ),
        RECOVERY_ENROLLMENT(
            subject = "ELÇİM — Kurtarma E-postası Doğrulama",
            heading = "Kurtarma E-postası",
            intro = "Bu adresi hesabınızın kurtarma e-postası yapmak için aşağıdaki kodu kullanın:",
        ),
    }

    data class Mail(val subject: String, val html: String, val text: String)

    /** Hesap yeni bir cihazda kurtarildiginda giden kodsuz bildirim. */
    fun recoveredOnNewDevice(): Mail {
        val heading = "Hesabınız Kurtarıldı"
        val body = "Hesabınız bu e-posta adresiyle yeni bir cihazda kurtarıldı. " +
            "Önceki cihazınızdaki oturum kapatıldı."
        val warning = "Bunu siz yapmadıysanız hesabınızı hemen yeniden kurtarın ve " +
            "kurtarma e-postanızın parolasını değiştirin."
        val html = layout(
            preheader = "Hesabınız yeni bir cihazda kurtarıldı.",
            heading = heading,
            body = paragraph(body) + alertBox(warning),
        )
        return Mail(
            subject = "$BRAND — Hesabınız yeni bir cihazda kurtarıldı",
            html = html,
            text = plain(heading, "$body\n\n$warning"),
        )
    }

    fun code(purpose: Purpose, code: String): Mail {
        // Kod sunucuda uretilir (6 rakam); yine de HTML'e yalniz rakam girer.
        val safe = code.filter(Char::isDigit)
        val html = layout(
            preheader = "$BRAND doğrulama kodunuz 10 dakika geçerlidir.",
            heading = purpose.heading,
            body = paragraph(purpose.intro) + codeBox(safe) + paragraph(EXPIRY_NOTE, muted = true),
        )
        val text = plain(purpose.heading, "${purpose.intro}\n\n$safe\n\n$EXPIRY_NOTE")
        return Mail(purpose.subject, html, text)
    }

    private fun paragraph(text: String, muted: Boolean = false): String {
        val color = if (muted) "#5D6570" else "#13161B"
        val size = if (muted) "13px" else "15px"
        val css = if (muted) "sc-mute" else "sc-ink"
        return """
              <p class="$css" style="margin:0 0 16px;font-family:$FONT;font-size:$size;line-height:1.65;color:$color;">$text</p>
        """.trimIndent()
    }

    private fun codeBox(digits: String): String = """
              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:4px 0 20px;">
                <tr>
                  <td class="sc-codebox" align="center" style="background:#EAF1FA;border:1px solid #CBD9F2;border-radius:14px;padding:22px 12px;">
                    <div class="sc-mute" style="font-family:$FONT;font-size:11px;font-weight:600;letter-spacing:1.6px;text-transform:uppercase;color:#5D6570;">Doğrulama kodu</div>
                    <div class="sc-code" style="margin-top:12px;font-family:$MONO;font-size:34px;line-height:1.1;font-weight:700;letter-spacing:8px;color:#1E52D9;">$digits</div>
                  </td>
                </tr>
              </table>
    """.trimIndent()

    private fun alertBox(text: String): String = """
              <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:4px 0 20px;">
                <tr>
                  <td class="sc-alert" style="background:#FDF4E3;border:1px solid #E3C98A;border-radius:14px;padding:16px 18px;font-family:$FONT;font-size:14px;line-height:1.6;color:#6B4E0E;">$text</td>
                </tr>
              </table>
    """.trimIndent()

    private fun plain(heading: String, body: String): String = """
        $BRAND
        $heading

        $body

        --
        Bu otomatik bir e-postadır, yanıtlamanıza gerek yok.
        Destek: $SUPPORT_MAIL
        $SITE
    """.trimIndent()

    private fun layout(preheader: String, heading: String, body: String): String =
        skeleton(preheader, heading).replace(BODY_MARKER, body)

    private const val BODY_MARKER = "<!--govde-->"

    private fun skeleton(preheader: String, heading: String): String = """
        <!DOCTYPE html>
        <html lang="tr">
        <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <meta name="supported-color-schemes" content="light dark">
        <title>$BRAND</title>
        <style>
          @media (prefers-color-scheme: dark) {
            .sc-bg { background:#0B1017 !important; }
            .sc-card { background:#151A21 !important; border-color:#1E242D !important; }
            .sc-ink { color:#ECEEF2 !important; }
            .sc-mute { color:#9BA3AE !important; }
            .sc-head { color:#5EA3FF !important; }
            .sc-codebox { background:#16203A !important; border-color:#2B4A8F !important; }
            .sc-code { color:#5EA3FF !important; }
            .sc-alert { background:#2A2213 !important; border-color:#6B5418 !important; color:#F0D9A4 !important; }
            .sc-link { color:#5EA3FF !important; }
          }
          @media only screen and (max-width:620px) {
            .sc-pad { padding-left:24px !important; padding-right:24px !important; }
            .sc-code { font-size:28px !important; letter-spacing:6px !important; }
          }
        </style>
        </head>
        <body style="margin:0;padding:0;background:#F4F2EC;">
        <div style="display:none;max-height:0;max-width:0;opacity:0;overflow:hidden;font-size:1px;line-height:1px;color:#F4F2EC;">$preheader&#8203;&#8203;&#8203;&#8203;&#8203;&#8203;&#8203;&#8203;</div>
        <table role="presentation" class="sc-bg" width="100%" cellpadding="0" cellspacing="0" border="0" style="width:100%;background:#F4F2EC;">
          <tr>
            <td align="center" style="padding:32px 12px 40px;">
              <table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:100%;">
                <tr>
                  <td align="center" style="padding:0 0 22px;">
                    <img src="$LOGO_URL" width="64" height="64" alt="$BRAND" style="display:block;width:64px;height:64px;border:0;outline:none;text-decoration:none;border-radius:16px;">
                  </td>
                </tr>
                <tr>
                  <td class="sc-card" style="background:#FFFFFF;border:1px solid #DEDAD0;border-radius:18px;">
                    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
                      <tr>
                        <td class="sc-pad" align="center" style="padding:36px 40px 0;">
                          <div class="sc-mute" style="font-family:$FONT;font-size:11px;font-weight:600;letter-spacing:3px;text-transform:uppercase;color:#8A929C;">$BRAND</div>
                          <h1 class="sc-head" style="margin:10px 0 0;font-family:$FONT;font-size:23px;line-height:1.3;font-weight:700;color:#1E52D9;">$heading</h1>
                        </td>
                      </tr>
                      <tr>
                        <td class="sc-pad" style="padding:26px 40px 20px;">
        <!--govde-->
                        </td>
                      </tr>
                    </table>
                  </td>
                </tr>
                <tr>
                  <td class="sc-pad" align="center" style="padding:26px 24px 0;">
                    <p class="sc-mute" style="margin:0 0 8px;font-family:$FONT;font-size:12px;line-height:1.7;color:#8A929C;">
                      Bu otomatik bir e-postadır, yanıtlamanıza gerek yok.<br>
                      Sorunuz varsa <a class="sc-link" href="mailto:$SUPPORT_MAIL" style="color:#1E52D9;text-decoration:none;">$SUPPORT_MAIL</a> adresine yazın.
                    </p>
                    <p class="sc-mute" style="margin:0;font-family:$FONT;font-size:12px;line-height:1.7;color:#8A929C;">
                      &copy; ${Year.now().value} $BRAND &middot;
                      <a class="sc-link" href="$SITE" style="color:#8A929C;text-decoration:underline;">elcim.com.tr</a> &middot;
                      <a class="sc-link" href="$PRIVACY_URL" style="color:#8A929C;text-decoration:underline;">Gizlilik</a> &middot;
                      <a class="sc-link" href="$TERMS_URL" style="color:#8A929C;text-decoration:underline;">Kullanım Şartları</a>
                    </p>
                  </td>
                </tr>
              </table>
            </td>
          </tr>
        </table>
        </body>
        </html>
    """.trimIndent()
}
