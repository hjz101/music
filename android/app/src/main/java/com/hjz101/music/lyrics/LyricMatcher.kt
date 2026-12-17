package com.hjz101.music.lyrics

import com.hjz101.music.model.LyricDocument
import com.hjz101.music.model.Track
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Improves lyric matching accuracy across installed plugins:
 * - Normalizes Traditional/Simplified Chinese, full-width/half-width, brackets & feat tags
 * - Enforces strict primary-artist & dynamic duration tolerance gates
 * - Penalizes version mismatches (DJ / Remix / Live / Cover / 伴奏 / 翻唱)
 * - Scores lyric document richness (word-level > synced > unsynced)
 */
object LyricMatcher {
    private val bracketRegex = Regex("""[\(\[（【《<].*?[\)\]）】》>]""")
    private val featRegex = Regex("""(?i)\b(feat|ft|featuring)\.?\s+.*$""")
    private val artistSplitRegex = Regex("""(?i)\s*(/|&|,|、|;| feat\.? | ft\.? | x |×)\s*""")
    private val nonWordRegex = Regex("""[\s\-_—·.,!?，。！？：:;；"'`~]+""")

    private val variantKeywords = listOf(
        "dj", "remix", "live", "cover", "instrumental", "karaoke", "acapella", "speed up", "sped up", "slowed",
        "翻唱", "伴奏", "现场", "纯音乐", "铃声", "片段", "加速", "降调", "吉他版", "钢琴版", "女生版", "男生版", "戏腔版"
    )

    private val instrumentalPlaceholders = listOf(
        "纯音乐，请欣赏", "纯音乐,请欣赏", "纯音乐", "此歌曲为没有填词的纯音乐", "instrumental"
    )

    // Common Traditional -> Simplified mappings for CJK track titles & artist names
    private val tradToSimp: Map<Char, Char> = buildMap {
        val pairs =
            "倫伦愛爱夢梦風风雲云聽听說说寫写樂乐聲声戀恋淚泪傷伤時間时間歲岁華华國国語语體体" +
                "飛飞鳥鸟魚鱼龍龙鳳凤銀银鐵铁燈灯煙烟燒烧殘残斷断絕绝離离別别歸归來来還还過过遠远" +
                "邊边裡里頭头髮发臉脸記记憶忆遺遗錯错對对誰谁麼么這这样樣嗎吗歡欢節节調调韻韵詩诗" +
                "詞词輯辑錄录響响場场現现實实虛虚畫画藍蓝紅红綠绿黃黄陽阳陰阴霧雾電电閃闪爍烁燦灿" +
                "爛烂輝辉溫温熱热涼凉凍冻漢汉粵粤臺台灣湾東东門门窗窗橋桥樓楼閣阁園园樹树葉叶櫻樱" +
                "楓枫蓮莲蘭兰曆历紀纪舊旧終终盡尽雙双隻只獨独單单憂忧鬱郁悵怅嘆叹問问語语喚唤喊喊" +
                "顏颜態态飄飘蕩荡搖摇擺摆轉转繞绕纏缠綿绵牽牵掛挂絆绊繫系結结緣缘運运願愿許许諾诺" +
                "約约尋寻覓觅開开關关閉闭鎖锁鑰钥鏡镜鐘钟錶表針针線线紙纸筆笔書书頁页劇剧戲戏演演" +
                "員员導导編编監监製制廠厂獎奖盃杯亞亚軍军戰战爭争勝胜負负輸输贏赢貴贵賤贱貧贫窮穷" +
                "達达榮荣興兴敗败飽饱餓饿輕轻軟软強强剛刚緊紧鬆松寬宽廣广狹狭淺浅濃浓濕湿乾干淨净" +
                "髒脏亂乱齊齐癢痒鹹咸鮮鲜醜丑麗丽艷艳嬌娇蒼苍蕪芜鬧闹靜静喧喧寧宁揚扬頓顿激激湧涌" +
                "濤涛淵渊澗涧佈布島岛嶼屿灘滩嶺岭巒峦峽峡巖岩塵尘霄霄恆恒軌轨跡迹輪轮迴回鄉乡鎮镇" +
                "莊庄驛驿館馆廳厅廟庙靈灵聖圣賢贤俠侠劍剑槍枪馬马駒驹駿骏駕驾馳驰騁骋騰腾躍跃詠咏" +
                "誦诵彈弹撥拨擊击鑼锣鈸钹箏筝簫箫嗩唢吶呐絃弦絲丝鈴铃鐺铛噹当轟轰嗚呜啞哑囈呓賦赋" +
                "辭辞頌颂讚赞輓挽謠谣諺谚謎谜魘魇覺觉瞭了解釋释懷怀棄弃捨舍驚惊懼惧堅坚韌韧執执著着" +
                "測测計计劃划謀谋術术藝艺異异緻致細细圓圆滿满憊惫懶懒奮奋拚拼闖闯遷迁遊游歷历經经" +
                "驗验證证確确認认識识載载傳传續续延延亙亘剎刹頃顷須须襲袭觸触撫抚擁拥親亲暱昵摯挚" +
                "誠诚懇恳禱祷賀贺慶庆禮礼儀仪誕诞壽寿週周晝昼曉晓暉晖獨独敘叙訴诉傾倾聆聆聞闻嚐尝" +
                "動动顫颤豔艳樑梁縈萦難难顧顾憐怜寶宝貝贝鑽钻瑪玛瑙瑙瑩莹澈澈長长闊阔遼辽無无極极" +
                "巔巅頂顶際际處处歸归錨锚艦舰艇艇槳桨羅罗盤盘圖图誌志銘铭繪绘塗涂鴉鸦繽缤紛纷絢绚" +
                "駁驳陳陈鏽锈蝕蚀廢废墟墟蹟迹蹤踪應应嘯啸鳴鸣囀啭鶯莺蟬蝉螢萤蟲虫獸兽鶴鹤鷹鹰鵬鹏" +
                "鴻鸿鷗鸥鴿鸽貓猫獅狮鯨鲸鯊鲨鯉鲤蝦虾龜龟傑杰偉伟俊俊陳陈張张鄭郑鄧邓劉刘趙赵孫孙" +
                "週周吳吴黃黄楊杨謝谢羅罗許许韓韩馮冯蕭萧盧卢蘇苏葉叶鍾钟盧卢韋韦萬万賴赖嚴严譚谭" +
                "鄧邓歐欧陽阳"
        var i = 0
        while (i + 1 < pairs.length) {
            val trad = pairs[i]
            val simp = pairs[i + 1]
            if (trad != simp) put(trad, simp)
            i += 2
        }
    }

    fun toSimplified(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            sb.append(tradToSimp[ch] ?: ch)
        }
        return sb.toString()
    }

    fun cleanTitle(raw: String): String {
        val noBrackets = bracketRegex.replace(raw, " ")
        val noFeat = featRegex.replace(noBrackets, " ")
        val beforeDash = noFeat.substringBefore(" - ").ifBlank { noFeat }
        return normalizeCompact(beforeDash)
    }

    fun buildSearchQuery(track: Track): String {
        val clean = bracketRegex.replace(track.title, " ")
            .let { featRegex.replace(it, " ") }
            .replace(Regex("\\s+"), " ")
            .trim()
            .ifBlank { track.title.trim() }
        val artist = track.artist.split(artistSplitRegex).firstOrNull()?.trim().orEmpty()
        return if (artist.isNotBlank() && artist != "未知歌手" && artist != "Unknown") {
            "$clean $artist"
        } else {
            clean
        }
    }

    /**
     * Scores how well [candidate] matches [target] track for lyric fetching.
     * Higher is better; scores below 42 should be rejected as likely wrong songs.
     */
    fun scoreCandidateTrack(target: Track, candidate: Track): Double {
        var score = 0.0

        val tTitle = cleanTitle(target.title)
        val cTitle = cleanTitle(candidate.title)
        val tRaw = normalizeCompact(target.title)
        val cRaw = normalizeCompact(candidate.title)

        score += when {
            tTitle.isNotEmpty() && tTitle == cTitle -> 52.0
            tRaw.isNotEmpty() && tRaw == cRaw -> 50.0
            tTitle.isNotEmpty() && cTitle.isNotEmpty() && (tTitle.contains(cTitle) || cTitle.contains(tTitle)) -> {
                val ratio = min(tTitle.length, cTitle.length).toDouble() / maxOf(tTitle.length, cTitle.length).coerceAtLeast(1)
                22.0 + 20.0 * ratio
            }
            else -> 32.0 * charJaccard(tTitle, cTitle)
        }

        val tArtists = splitArtists(target.artist)
        val cArtists = splitArtists(candidate.artist)
        if (tArtists.isNotEmpty() && cArtists.isNotEmpty()) {
            val primaryTarget = tArtists.first()
            val primaryExact = cArtists.any { it == primaryTarget }
            val anyExact = tArtists.any { ta -> cArtists.any { ca -> ta == ca } }
            val partialOverlap = tArtists.any { ta -> cArtists.any { ca -> ta.contains(ca) || ca.contains(ta) } }
            score += when {
                primaryExact -> 32.0
                anyExact -> 26.0
                partialOverlap -> 16.0
                else -> -30.0 // Hard identity penalty when primary artist clearly disagrees
            }
        }

        // Dynamic duration tolerance: tighter for short songs, ceiling 12s
        val tDur = target.durationSec?.takeIf { it > 10.0 }
        val cDur = candidate.durationSec?.takeIf { it > 10.0 }
        if (tDur != null && cDur != null) {
            val diff = abs(tDur - cDur)
            val maxAllowed = min(12.0, max(3.5, tDur * 0.045))
            score += when {
                diff <= 2.0 -> 20.0
                diff <= 5.0 -> 14.0
                diff <= maxAllowed -> 6.0
                diff <= 18.0 -> -10.0
                else -> -25.0
            }
        }

        // Penalize DJ/Live/Remix/Cover/伴奏 mismatch unless target itself has that keyword
        val targetLower = toSimplified(target.title).lowercase()
        val candLower = toSimplified(candidate.title).lowercase()
        for (kw in variantKeywords) {
            val targetHas = targetLower.contains(kw)
            val candHas = candLower.contains(kw)
            if (candHas && !targetHas) {
                score -= 28.0
                break
            } else if (targetHas && candHas) {
                score += 6.0
                break
            }
        }

        return score
    }

    /**
     * Scores a parsed [LyricDocument] by quality & completeness.
     */
    fun scoreLyricDocument(doc: LyricDocument?): Int {
        if (doc == null || doc.lines.isEmpty()) return 0
        if (doc.lines.size <= 2) {
            val combined = doc.lines.joinToString(" ") { it.text }.lowercase()
            if (instrumentalPlaceholders.any { combined.contains(it) }) return 5
        }
        val base = when {
            doc.isSynced && doc.hasWordTiming -> 115
            doc.isSynced -> 65
            else -> 20
        }
        val lineBonus = min(doc.lines.size, 30)
        val transBonus = if (doc.lines.any { !it.translation.isNullOrBlank() }) 10 else 0
        return base + lineBonus + transBonus
    }

    private fun splitArtists(raw: String): List<String> =
        raw.split(artistSplitRegex)
            .map { normalizeCompact(it) }
            .filter { it.isNotEmpty() && it != "未知歌手" && it != "unknown" }

    private fun normalizeCompact(input: String): String =
        nonWordRegex.replace(toSimplified(toHalfWidth(input)).lowercase(), "")

    private fun toHalfWidth(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            when {
                ch == '\u3000' -> sb.append(' ')
                ch in '\uFF01'..'\uFF5E' -> sb.append((ch.code - 0xFEE0).toChar())
                else -> sb.append(ch)
            }
        }
        return sb.toString()
    }

    private fun charJaccard(a: String, b: String): Double {
        if (a.isEmpty() || b.isEmpty()) return 0.0
        val setA = a.toSet()
        val setB = b.toSet()
        val inter = setA.intersect(setB).size
        val union = setA.union(setB).size
        return if (union == 0) 0.0 else inter.toDouble() / union.toDouble()
    }
}
