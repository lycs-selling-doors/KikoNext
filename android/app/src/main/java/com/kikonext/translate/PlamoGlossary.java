package com.kikonext.translate;

import android.content.res.AssetManager;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class PlamoGlossary {
    public static final String ASSET_PATH = "plamo/plamo_08b_v2_glossary.json";
    public static final String EXPECTED_SHA256 =
            "f8266ee80272ea7fad31943a8fcb847ae31e4263be95f2a888af80f781c1dcc9";
    public static final int DEFAULT_MAX_TERMS = 3;

    public record Term(String ja, String zh) {
        public Map<String, Object> toMap() {
            var map = new LinkedHashMap<String, Object>();
            map.put("ja", ja);
            map.put("zh", zh);
            return map;
        }
    }

    private enum ScriptKind {
        PURE_KATAKANA,
        PURE_KANJI,
        PURE_HIRAGANA,
        MIXED
    }

    private record Entry(String ja, String zh, ScriptKind kind) {}

    private record SpanMatch(int start, int end, Term term) {}

    private final String version;
    private final String sha256;
    private final int maxTermsPerSentence;
    private final List<Entry> entriesByLengthDesc;
    private final List<Term> allTerms;

    private PlamoGlossary(String version, String sha256, int maxTermsPerSentence, List<Entry> entries) {
        this.version = version;
        this.sha256 = sha256;
        this.maxTermsPerSentence = Math.max(1, maxTermsPerSentence);
        var sorted = new ArrayList<>(entries);
        sorted.sort(Comparator.comparingInt((Entry e) -> e.ja().length()).reversed().thenComparing(Entry::ja));
        this.entriesByLengthDesc = List.copyOf(sorted);
        var terms = new ArrayList<Term>(entries.size());
        for (var e : entries) {
            terms.add(new Term(e.ja(), e.zh()));
        }
        this.allTerms = List.copyOf(terms);
    }

    public static PlamoGlossary empty() {
        return new PlamoGlossary("unavailable", "", DEFAULT_MAX_TERMS, List.of());
    }

    public static PlamoGlossary fromAssets(AssetManager assets) throws IOException {
        try (InputStream in = assets.open(ASSET_PATH)) {
            var out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            for (int n; (n = in.read(buf)) != -1; ) {
                out.write(buf, 0, n);
            }
            return fromBytes(out.toByteArray());
        }
    }

    public static PlamoGlossary fromJson(String jsonText) throws IOException {
        return fromBytes(jsonText.getBytes(StandardCharsets.UTF_8));
    }

    static PlamoGlossary fromBytes(byte[] bytes) throws IOException {
        String text = new String(bytes, StandardCharsets.UTF_8).replace("\r\n", "\n");
        String hash = sha256Hex(text.getBytes(StandardCharsets.UTF_8));
        try {
            JSONObject root = new JSONObject(text);
            String version = root.optString("version", "unknown");
            int maxTerms = DEFAULT_MAX_TERMS;
            JSONObject rules = root.optJSONObject("matching_rules");
            if (rules != null) {
                maxTerms = rules.optInt("max_terms_per_sentence", DEFAULT_MAX_TERMS);
            }
            JSONObject termsObj = root.optJSONObject("terms");
            var entries = new ArrayList<Entry>();
            if (termsObj != null) {
                for (Iterator<String> it = termsObj.keys(); it.hasNext(); ) {
                    String ja = it.next();
                    String zh = termsObj.optString(ja, "").trim();
                    if (ja == null || ja.isEmpty() || zh.isEmpty()) continue;
                    entries.add(new Entry(ja, zh, classifyScript(ja)));
                }
            }
            return new PlamoGlossary(version, hash, maxTerms, entries);
        } catch (JSONException invalid) {
            throw new IOException("Invalid PLaMo glossary JSON", invalid);
        }
    }

    public String version() {
        return version;
    }

    public String sha256() {
        return sha256;
    }

    public int count() {
        return allTerms.size();
    }

    public int maxTermsPerSentence() {
        return maxTermsPerSentence;
    }

    public boolean ready() {
        return !allTerms.isEmpty();
    }

    public List<Term> search(String query, int limit) {
        int cap = Math.max(1, Math.min(limit, 600));
        String needle = query == null ? "" : query.trim().toLowerCase(Locale.ROOT);
        var out = new ArrayList<Term>(Math.min(cap, allTerms.size()));
        for (var term : allTerms) {
            if (needle.isEmpty()
                    || term.ja().toLowerCase(Locale.ROOT).contains(needle)
                    || term.zh().toLowerCase(Locale.ROOT).contains(needle)) {
                out.add(term);
                if (out.size() >= cap) break;
            }
        }
        return out;
    }

    /**
     * Exact glossary matcher matching PLaMo-08B V2 production rules:
     * - longest_non_overlapping
     * - boundary guards: pure_katakana, pure_kanji, pure_hiragana
     * - capped at max_terms_per_sentence (3), ordered by appearance in sentence.
     */
    public List<Term> match(String text) {
        if (text == null || text.isEmpty() || entriesByLengthDesc.isEmpty()) {
            return List.of();
        }
        int len = text.length();
        boolean[] occupied = new boolean[len];
        var accepted = new ArrayList<SpanMatch>();
        for (var entry : entriesByLengthDesc) {
            String needle = entry.ja();
            int nLen = needle.length();
            if (nLen > len) continue;
            int from = 0;
            while (from <= len - nLen) {
                int idx = text.indexOf(needle, from);
                if (idx < 0) break;
                int end = idx + nLen;
                if (!overlaps(occupied, idx, end) && passesBoundaryGuard(text, idx, end, entry.kind())) {
                    for (int i = idx; i < end; i++) occupied[i] = true;
                    accepted.add(new SpanMatch(idx, end, new Term(entry.ja(), entry.zh())));
                }
                from = idx + 1;
            }
        }
        if (accepted.isEmpty()) return List.of();
        accepted.sort(Comparator.comparingInt(SpanMatch::start));
        int cap = Math.min(maxTermsPerSentence, accepted.size());
        var result = new ArrayList<Term>(cap);
        for (int i = 0; i < cap; i++) {
            result.add(accepted.get(i).term());
        }
        return result;
    }

    public static String buildPfml3Prompt(String jaText, String prevContext, List<Term> matchedTerms) {
        String cleanJa = sanitizePfml(jaText == null ? "" : jaText.trim());
        String cleanPrev = prevContext == null ? "" : sanitizePfml(prevContext.trim());
        var sb = new StringBuilder(128 + cleanJa.length() + cleanPrev.length());
        sb.append("<|plamo:tag|>dataset<|plamo:msg|>translation");
        if (!cleanPrev.isEmpty()) {
            sb.append("<|plamo:tag|>context<|plamo:msg|>").append(cleanPrev);
        }
        if (matchedTerms != null && !matchedTerms.isEmpty()) {
            sb.append("<|plamo:tag|>glossary");
            for (var term : matchedTerms) {
                sb.append("<|plamo:index|>").append(sanitizePfml(term.ja()))
                        .append("<|plamo:item|>").append(sanitizePfml(term.zh()));
            }
        }
        sb.append("<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>ja<|plamo:msg|>").append(cleanJa);
        sb.append("<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>zh-hans<|plamo:msg|>");
        return sb.toString();
    }

    public static String cleanTranslationOutput(String raw) {
        if (raw == null) return "";
        String cleaned = raw;
        int tagIdx = cleaned.indexOf("<|plamo:tag|>");
        if (tagIdx >= 0) cleaned = cleaned.substring(0, tagIdx);
        int bosIdx = cleaned.indexOf("<|plamo:bos|>");
        if (bosIdx >= 0) cleaned = cleaned.substring(0, bosIdx);
        return cleaned.replace("<|plamo:eos|>", "").strip();
    }

    private static String sanitizePfml(String value) {
        return value.replace("<|plamo:", "");
    }

    private static boolean overlaps(boolean[] occupied, int start, int end) {
        for (int i = start; i < end; i++) {
            if (occupied[i]) return true;
        }
        return false;
    }

    private static boolean passesBoundaryGuard(String text, int start, int end, ScriptKind kind) {
        return switch (kind) {
            case PURE_KATAKANA -> (start == 0 || !isKatakana(text.charAt(start - 1)))
                    && (end >= text.length() || !isKatakana(text.charAt(end)));
            case PURE_KANJI -> (start == 0 || !isKanji(text.charAt(start - 1)))
                    && (end >= text.length() || !isKanji(text.charAt(end)));
            case PURE_HIRAGANA -> start == 0 || !isKanji(text.charAt(start - 1));
            case MIXED -> true;
        };
    }

    private static ScriptKind classifyScript(String term) {
        boolean allKatakana = true;
        boolean allKanji = true;
        boolean allHiragana = true;
        for (int i = 0; i < term.length(); i++) {
            char c = term.charAt(i);
            if (!isKatakana(c)) allKatakana = false;
            if (!isKanji(c)) allKanji = false;
            if (!isHiragana(c)) allHiragana = false;
        }
        if (allKatakana) return ScriptKind.PURE_KATAKANA;
        if (allKanji) return ScriptKind.PURE_KANJI;
        if (allHiragana) return ScriptKind.PURE_HIRAGANA;
        return ScriptKind.MIXED;
    }

    static boolean isKatakana(char c) {
        return (c >= '\u30A1' && c <= '\u30FA') || c == '\u30FC';
    }

    static boolean isHiragana(char c) {
        return c >= '\u3041' && c <= '\u3096';
    }

    static boolean isKanji(char c) {
        return (c >= '\u4E00' && c <= '\u9FFF')
                || (c >= '\u3400' && c <= '\u4DBF')
                || c == '\u3005';
    }

    private static String sha256Hex(byte[] bytes) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] digest = md.digest(bytes);
            var sb = new StringBuilder(64);
            for (byte b : digest) sb.append(String.format(Locale.ROOT, "%02x", b & 0xff));
            return sb.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }
}
