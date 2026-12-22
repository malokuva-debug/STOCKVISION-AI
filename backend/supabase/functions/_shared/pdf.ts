// A small PDF writer: text in Inter, boxes, the logo. Enough for a report, and nothing to download when a function starts.
import { bold, logo, regular } from './pdf-assets.ts';

type Color = string;                      // '#rrggbb'
export type Font = 'regular' | 'bold';
export interface TextStyle { size?: number; font?: Font; color?: Color; align?: 'left' | 'right' | 'center'; max?: number }
const maps = { regular: new Map<number, [number, number]>(), bold: new Map<number, [number, number]>() };
for (const [k, f] of [['regular', regular], ['bold', bold]] as const) for (let i = 0; i < f.glyphs.length; i += 3) maps[k].set(f.glyphs[i], [f.glyphs[i + 1], f.glyphs[i + 2]]);
const bytes = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
const latin = (s: string) => Uint8Array.from(s, (c) => c.charCodeAt(0) & 255);
const n = (x: number) => String(Math.round(x * 100) / 100);
const rgb = (c: Color) => [1, 3, 5].map((i) => n(parseInt(c.slice(i, i + 2), 16) / 255)).join(' ');
const glyphs = (s: string, f: Font) => [...s.normalize('NFC')].map((c) => maps[f].get(c.codePointAt(0)!) ?? maps[f].get(63)!);
export const widthOf = (s: string, size: number, f: Font = 'regular') => glyphs(s, f).reduce((w, g) => w + g[1], 0) * size / 1000;
async function deflate(data: Uint8Array) { return new Uint8Array(await new Response(new Blob([data as Uint8Array<ArrayBuffer>]).stream().pipeThrough(new CompressionStream('deflate'))).arrayBuffer()); }

/** Positions are in points from the top left corner of an A4 page. */
export class Pdf {
  static readonly width = 595.28; static readonly height = 841.89;
  private pages: string[][] = [];
  title: string; language: string;
  constructor(title: string, language: string) { this.title = title; this.language = language; }
  get count() { return this.pages.length; }
  addPage() { this.pages.push([]); }
  private put(s: string, page = this.pages.length - 1) { this.pages[page].push(s); }
  rect(x: number, y: number, w: number, h: number, color: Color, radius = 0) {
    const r = Math.min(radius, w / 2, h / 2), top = Pdf.height - y, low = top - h, k = r * 0.5523;
    if (w <= 0 || h <= 0) return;
    if (!r) { this.put(`${rgb(color)} rg ${n(x)} ${n(low)} ${n(w)} ${n(h)} re f`); return; }
    this.put(`${rgb(color)} rg ${n(x + r)} ${n(low)} m ${n(x + w - r)} ${n(low)} l ${n(x + w - r + k)} ${n(low)} ${n(x + w)} ${n(low + r - k)} ${n(x + w)} ${n(low + r)} c ${n(x + w)} ${n(top - r)} l ${n(x + w)} ${n(top - r + k)} ${n(x + w - r + k)} ${n(top)} ${n(x + w - r)} ${n(top)} c ${n(x + r)} ${n(top)} l ${n(x + r - k)} ${n(top)} ${n(x)} ${n(top - r + k)} ${n(x)} ${n(top - r)} c ${n(x)} ${n(low + r)} l ${n(x)} ${n(low + r - k)} ${n(x + r - k)} ${n(low)} ${n(x + r)} ${n(low)} c f`);
  }
  /** `y` is the baseline. Text longer than `max` points ends with an ellipsis. */
  text(s: string, x: number, y: number, { size = 9, font = 'regular', color = '#14213d', align = 'left', max }: TextStyle = {}, page?: number) {
    if (max && widthOf(s, size, font) > max) { let c = [...s]; while (c.length && widthOf(c.join('') + '…', size, font) > max) c = c.slice(0, -1); s = c.join('').trimEnd() + '…'; }
    const left = align === 'left' ? x : x - widthOf(s, size, font) / (align === 'right' ? 1 : 2), hex = glyphs(s, font).map((g) => g[0].toString(16).padStart(4, '0')).join('');
    this.put(`BT /${font === 'bold' ? 'B' : 'R'} ${n(size)} Tf ${rgb(color)} rg ${n(left)} ${n(Pdf.height - y)} Td <${hex}> Tj ET`, page);
  }
  logo(x: number, y: number, size: number) { this.put(`q ${n(size)} 0 0 ${n(size)} ${n(x)} ${n(Pdf.height - y - size)} cm /L Do Q`); }

  async save(): Promise<Uint8Array> {
    const out: Uint8Array[] = [], at: number[] = []; let length = 0;
    const add = (b: Uint8Array) => { out.push(b); length += b.length; }, object = (id: number, dict: string, stream?: Uint8Array) => {
      at[id] = length; add(latin(`${id} 0 obj\n${stream ? dict.replace(/>>$/, `/Length ${stream.length}>>`) : dict}\n`)); if (stream) { add(latin('stream\n')); add(stream); add(latin('\nendstream\n')); } add(latin('endobj\n'));
    };
    const utf16 = (s: string) => '<FEFF' + [...Array(s.length).keys()].map((i) => s.charCodeAt(i).toString(16).padStart(4, '0')).join('') + '>';
    add(latin('%PDF-1.7\n%\xe2\xe3\xcf\xd3\n'));
    const first = 16, kids = this.pages.map((_, i) => `${first + i * 2} 0 R`).join(' ');
    object(1, `<</Type/Catalog/Pages 2 0 R/Lang(${this.language})/ViewerPreferences<</DisplayDocTitle true>>>>`);
    object(2, `<</Type/Pages/Count ${this.pages.length}/Kids[${kids}]/MediaBox[0 0 ${Pdf.width} ${Pdf.height}]/Resources<</Font<</R 4 0 R/B 9 0 R>>/XObject<</L 15 0 R>>>>>>`);
    object(3, `<</Title ${utf16(this.title)}/Creator(Gastro Smart)/Producer(Gastro Smart)>>`);
    for (const [id, key, f] of [[4, 'regular', regular], [9, 'bold', bold]] as const) {
      const name = key === 'bold' ? 'GASTRO+Inter-SemiBold' : 'GASTRO+Inter-Regular', all = [...maps[key]].sort((a, b) => a[1][0] - b[1][0]), hex = (x: number) => x.toString(16).padStart(4, '0');
      object(id, `<</Type/Font/Subtype/Type0/BaseFont/${name}/Encoding/Identity-H/DescendantFonts[${id + 1} 0 R]/ToUnicode ${id + 4} 0 R>>`);
      object(id + 1, `<</Type/Font/Subtype/CIDFontType2/BaseFont/${name}/CIDSystemInfo<</Registry(Adobe)/Ordering(Identity)/Supplement 0>>/FontDescriptor ${id + 2} 0 R/CIDToGIDMap/Identity/DW 600/W[${all.map(([, g]) => `${g[0]}[${g[1]}]`).join(' ')}]>>`);
      object(id + 2, `<</Type/FontDescriptor/FontName/${name}/Flags 4/FontBBox[-740 -320 2600 1100]/ItalicAngle 0/Ascent 968/Descent -241/CapHeight 727/StemV ${key === 'bold' ? 120 : 80}/FontFile2 ${id + 3} 0 R>>`);
      object(id + 3, `<</Filter/FlateDecode/Length1 ${f.size}>>`, bytes(f.data));
      const parts: string[] = []; for (let i = 0; i < all.length; i += 100) { const x = all.slice(i, i + 100); parts.push(`${x.length} beginbfchar\n${x.map(([c, g]) => `<${hex(g[0])}> <${hex(c)}>`).join('\n')}\nendbfchar`); }
      object(id + 4, '<</Filter/FlateDecode>>', await deflate(latin(`/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CMapName /X def /CMapType 2 def 1 begincodespacerange <0000> <ffff> endcodespacerange\n${parts.join('\n')}\nendcmap end end`)));
    }
    object(14, `<</Type/XObject/Subtype/Image/Width ${logo.width}/Height ${logo.height}/ColorSpace/DeviceGray/BitsPerComponent 8/Filter/FlateDecode>>`, bytes(logo.alpha));
    object(15, `<</Type/XObject/Subtype/Image/Width ${logo.width}/Height ${logo.height}/ColorSpace/DeviceRGB/BitsPerComponent 8/SMask 14 0 R/Filter/FlateDecode>>`, bytes(logo.rgb));
    for (const [i, p] of this.pages.entries()) { object(first + i * 2, `<</Type/Page/Parent 2 0 R/Contents ${first + i * 2 + 1} 0 R>>`); object(first + i * 2 + 1, '<</Filter/FlateDecode>>', await deflate(latin(p.join('\n')))); }
    const size = first + this.pages.length * 2, start = length;
    add(latin(`xref\n0 ${size}\n0000000000 65535 f \n${Array.from({ length: size - 1 }, (_, i) => at[i + 1] === undefined ? '0000000000 65535 f \n' : `${String(at[i + 1]).padStart(10, '0')} 00000 n \n`).join('')}trailer\n<</Size ${size}/Root 1 0 R/Info 3 0 R>>\nstartxref\n${start}\n%%EOF\n`));
    const all = new Uint8Array(length); let o = 0; for (const b of out) { all.set(b, o); o += b.length; } return all;
  }
}
