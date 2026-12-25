// Sources/IqraReader/ReaderAssets/bridge.js
// The ONLY channel between book content and the app (spec: Thorium's preload pattern).
// Runs as a module in the reader page; talks to Swift via webkit.messageHandlers.iqra.
import './vendor/foliate-js/view.js'
import { EPUB } from './vendor/foliate-js/epub.js'
import { configure, ZipReader, BlobReader, TextWriter, BlobWriter } from './vendor/foliate-js/vendor/zip.js'
import { Overlayer } from './vendor/foliate-js/overlayer.js'

const post = payload => window.webkit?.messageHandlers?.iqra?.postMessage(payload)
window.addEventListener('error', e => post({ type: 'error', message: String(e.message) }))
window.addEventListener('unhandledrejection', e => post({ type: 'error', message: String(e.reason) }))

// Pure-JS SHA-1 (custom schemes are not secure contexts, so crypto.subtle is
// unavailable). Needed only for IDPF font deobfuscation. Input/output: ArrayBuffer.
const sha1 = async buffer => {
    const rotl = (n, b) => (n << b) | (n >>> (32 - b))
    const bytes = new Uint8Array(buffer)
    const ml = bytes.length
    const withPadding = new Uint8Array(((ml + 8) >> 6 << 6) + 64)
    withPadding.set(bytes)
    withPadding[ml] = 0x80
    const dv = new DataView(withPadding.buffer)
    dv.setUint32(withPadding.length - 4, ml << 3)
    dv.setUint32(withPadding.length - 8, ml / 0x20000000 | 0)
    let [h0, h1, h2, h3, h4] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]
    const w = new Uint32Array(80)
    for (let i = 0; i < withPadding.length; i += 64) {
        for (let j = 0; j < 16; j++) w[j] = dv.getUint32(i + j * 4)
        for (let j = 16; j < 80; j++) w[j] = rotl(w[j-3] ^ w[j-8] ^ w[j-14] ^ w[j-16], 1)
        let [a, b, c, d, e] = [h0, h1, h2, h3, h4]
        for (let j = 0; j < 80; j++) {
            const [f, k] = j < 20 ? [(b & c) | (~b & d), 0x5A827999]
                : j < 40 ? [b ^ c ^ d, 0x6ED9EBA1]
                : j < 60 ? [(b & c) | (b & d) | (c & d), 0x8F1BBCDC]
                : [b ^ c ^ d, 0xCA62C1D6]
            const t = (rotl(a, 5) + f + e + k + w[j]) | 0
            e = d; d = c; c = rotl(b, 30); b = a; a = t
        }
        h0 = (h0 + a) | 0; h1 = (h1 + b) | 0; h2 = (h2 + c) | 0; h3 = (h3 + d) | 0; h4 = (h4 + e) | 0
    }
    const out = new DataView(new ArrayBuffer(20))
    ;[h0, h1, h2, h3, h4].forEach((h, i) => out.setUint32(i * 4, h >>> 0))
    return out.buffer
}

const view = document.createElement('foliate-view')
document.body.append(view)
let sectionHrefs = []

view.addEventListener('relocate', e => {
    const { cfi, fraction, tocItem, section } = e.detail
    const rawSpineIndex = section?.current
    const spineIndex = Number.isInteger(rawSpineIndex) && rawSpineIndex >= 0 ? rawSpineIndex : 0
    post({
        type: 'relocate',
        spineIndex,
        spineHref: sectionHrefs[spineIndex] ?? null,
        cfi: cfi ?? null,
        progressionInChapter: null, // section-level fraction is renderer-internal; display-only anyway
        totalProgression: Number.isFinite(fraction) ? fraction : 0, // foliate-js can emit NaN mid-layout; never post a non-finite number
        tocLabel: tocItem?.label ?? null,
    })
})

// --- annotations + selection (M3) ---
const annotations = new Map()   // cfi -> { value, color, kind, id }; the page-side mirror of the
                                // DB, re-drawn per section because foliate overlays die with the iframe.
let currentIndex = 0
let searchIter = null

// Grab up to `n` chars of text before/after a range's boundaries for fuzzy re-anchoring.
const contextText = (range, n = 40) => {
    const beforeR = range.cloneRange(); beforeR.collapse(true)
    beforeR.setStart(range.startContainer.ownerDocument.body, 0)
    const afterR = range.cloneRange(); afterR.collapse(false)
    const body = range.startContainer.ownerDocument.body
    afterR.setEnd(body, body.childNodes.length)
    const tail = s => s.length > n ? s.slice(-n) : s
    const head = s => s.length > n ? s.slice(0, n) : s
    return { before: tail(beforeR.toString()), highlight: range.toString(), after: head(afterR.toString()) }
}

view.addEventListener('load', ({ detail: { doc, index } }) => {
    currentIndex = index
    const emit = () => {
        const sel = doc.getSelection()
        if (!sel || sel.isCollapsed || !sel.rangeCount) { post({ type: 'selectionCleared' }); return }
        const range = sel.getRangeAt(0)
        const fr = doc.defaultView.frameElement.getBoundingClientRect()
        const r = range.getBoundingClientRect()
        post({
            type: 'selected',
            text: sel.toString(),
            cfi: view.getCFI(index, range),
            rect: { x: r.left + fr.left, y: r.top + fr.top, width: r.width, height: r.height },
            spineIndex: index,
            totalProgression: view.lastLocation?.fraction ?? 0,
            textContext: contextText(range),
        })
    }
    doc.addEventListener('pointerup', emit)
    doc.addEventListener('selectionchange', () => {
        if (doc.getSelection()?.isCollapsed) post({ type: 'selectionCleared' })
    })
})

view.addEventListener('draw-annotation', ({ detail: { draw, annotation } }) => {
    // Only highlights/notes draw a fill; bookmarks are position-only (no overlay).
    if (annotation.kind === 'bookmark') return
    draw(Overlayer.highlight, { color: annotation.color ?? '#F7D774' })
})

view.addEventListener('create-overlay', ({ detail: { index } }) => {
    currentIndex = index
    for (const a of annotations.values()) view.addAnnotation(a)   // no-op for non-visible sections
})

view.addEventListener('show-annotation', ({ detail: { value } }) => {
    const e = annotations.get(value)
    post({ type: 'annotationTapped', id: e?.id ?? null, value })
})

const flattenTOC = items => (items ?? []).map(({ label, href, subitems }) =>
    ({ label: label ?? '', href: href ?? null, subitems: subitems?.length ? flattenTOC(subitems) : null }))

const getCSS = s => [`
    @namespace epub "http://www.idpf.org/2007/ops";
    html { color-scheme: light dark; }
`, `
    html, body { color: ${s.theme.foreground} !important;
                 background: ${s.theme.background} !important; }
    html { font-size: ${s.fontSizePercent}% !important; }
    html, body, p, li, blockquote, dd {
        line-height: ${s.lineHeight} !important;
        text-align: ${s.justify ? 'justify' : 'start'};
    }
    ${s.fontFamily ? `html, body, p, li, blockquote, dd { font-family: ${s.fontFamily} !important; }` : ''}
`]

const applySettings = s => {
    view.renderer.setAttribute('flow', s.flow === 'scrolled' ? 'scrolled' : 'paginated')
    view.renderer.setStyles?.(getCSS(s))
}

window.iqra = {
    async start(config) {
        try {
            const res = await fetch('/book.epub')
            if (!res.ok) throw new Error(`book fetch failed: ${res.status}`)
            const blob = await res.blob()
            configure({ useWebWorkers: false })
            const reader = new ZipReader(new BlobReader(blob))
            const entries = await reader.getEntries()
            const map = new Map(entries.map(e => [e.filename, e]))
            const load = f => (name, ...args) =>
                map.has(name) ? map.get(name).getData(new f(...args)) : null
            const book = await new EPUB({
                loadText: load(TextWriter),
                loadBlob: name => map.has(name) ? map.get(name).getData(new BlobWriter()) : null,
                getSize: name => map.get(name)?.uncompressedSize ?? 0,
                sha1,
            }).init()
            await view.open(book)
            sectionHrefs = (book.sections ?? []).map(s => s.id ?? null)
            applySettings(config.settings)
            post({
                type: 'loaded',
                title: typeof book.metadata?.title === 'string'
                    ? book.metadata.title
                    : Object.values(book.metadata?.title ?? {})[0] ?? null,
                toc: flattenTOC(book.toc),
            })
            await view.init({ lastLocation: config.lastCFI ?? undefined, showTextStart: true })
        } catch (err) {
            post({ type: 'error', message: String(err?.message ?? err) })
        }
    },
    goTo: target => view.goTo(target),
    next: () => view.next(),
    prev: () => view.prev(),
    setAppearance: s => applySettings(s),
    addAnnotation(a) {
        const entry = { value: a.cfi, color: a.color, kind: a.kind, id: a.id }
        annotations.set(a.cfi, entry)
        view.addAnnotation(entry)   // draws now if the section is visible; else create-overlay redraws later
    },
    removeAnnotation(a) {
        annotations.delete(a.cfi)
        view.deleteAnnotation({ value: a.cfi })
    },
    deselect() { view.deselect() },
    async search(opts) {
        this.clearSearch()
        searchIter = view.search(opts)   // opts: { query, matchCase, matchDiacritics, matchWholeWords }
        try {
            for await (const r of searchIter) {
                if (r === 'done') break
                else if (r.subitems) for (const it of r.subitems)
                    post({ type: 'searchHit', cfi: it.cfi, excerpt: it.excerpt, label: r.label, spineIndex: spineIndexOf(it.cfi) })
                else if (r.cfi) post({ type: 'searchHit', cfi: r.cfi, excerpt: r.excerpt, label: null, spineIndex: spineIndexOf(r.cfi) })
                else if (r.progress != null) post({ type: 'searchProgress', progress: r.progress })
            }
        } catch (e) { post({ type: 'error', message: 'search: ' + (e?.message ?? e) }) }
        finally { post({ type: 'searchDone' }) }   // always clear the spinner: success, error, or cancellation
    },
    clearSearch() { searchIter?.return?.(); searchIter = null; view.clearSearch() },
}

// foliate's whole-book search yields { label, subitems } per section without the section's
// spine index, so recover it from the hit's CFI. null if it can't be resolved.
function spineIndexOf(cfi) {
    try {
        const index = view.resolveCFI(cfi)?.index
        return Number.isInteger(index) && index >= 0 ? index : null
    } catch { return null }
}

post({ type: 'ready' })
