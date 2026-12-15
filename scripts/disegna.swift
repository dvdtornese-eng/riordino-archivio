// disegna.swift — disegna l'icona del programma e lo sfondo del DMG, senza risorse esterne (niente da scaricare).
// Uso (solo sul Mac):  swift scripts/disegna.swift <cartella di uscita>
// Scrive:  icona-1024.png  (l'icona, 1024×1024: crea-app.sh ne ricava le misure dell'.icns)
//          sfondo-dmg.png  (640×440: la finestra del DMG con «trascina nella cartella Applicazioni»)
// Solo forme semplici e il carattere di sistema: nessun simbolo o immagine con licenza.

import AppKit

let argomenti = CommandLine.arguments
guard argomenti.count == 2 else {
    FileHandle.standardError.write(Data("Uso: swift disegna.swift <cartella di uscita>\n".utf8))
    exit(1)
}
let uscita = URL(fileURLWithPath: argomenti[1], isDirectory: true)
try FileManager.default.createDirectory(at: uscita, withIntermediateDirectories: true)

/// Disegna in una bitmap (origine in basso a sinistra, come AppKit) e la salva in PNG.
func disegna(_ nome: String, _ larghezza: Int, _ altezza: Int, _ corpo: (CGRect) -> Void) throws {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: larghezza, pixelsHigh: altezza,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
        throw NSError(domain: "disegna", code: 1)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    corpo(CGRect(x: 0, y: 0, width: larghezza, height: altezza))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "disegna", code: 2) }
    try png.write(to: uscita.appendingPathComponent(nome))
}

func colore(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

// MARK: - l'icona: un riquadro azzurro con tre fogli in ordine e un segno di spunta

try disegna("icona-1024.png", 1024, 1024) { tela in
    // il riquadro dell'icona (stile macOS: margine e angoli morbidi)
    let fondo = NSBezierPath(roundedRect: tela.insetBy(dx: 100, dy: 100), xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let ombra = NSShadow()
    ombra.shadowColor = colore(0, 0, 0, 0.30)
    ombra.shadowOffset = NSSize(width: 0, height: -12)
    ombra.shadowBlurRadius = 28
    ombra.set()
    colore(40, 120, 220).setFill()
    fondo.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: colore(64, 156, 255), ending: colore(28, 166, 150))?.draw(in: fondo, angle: -90)

    // tre fogli (foto, posta, documenti) uno sopra l'altro, in ordine
    let fogli: [(CGFloat, NSColor)] = [(0, colore(255, 255, 255, 0.55)), (1, colore(255, 255, 255, 0.78)),
                                       (2, colore(255, 255, 255, 1))]
    for (i, tinta) in fogli {
        let r = CGRect(x: 262 + i * 46, y: 300 + i * 70, width: 420, height: 300)
        let foglio = NSBezierPath(roundedRect: r, xRadius: 36, yRadius: 36)
        NSGraphicsContext.saveGraphicsState()
        let o = NSShadow()
        o.shadowColor = colore(0, 40, 80, 0.25)
        o.shadowOffset = NSSize(width: 0, height: -8)
        o.shadowBlurRadius = 16
        o.set()
        tinta.setFill()
        foglio.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    // righe sul foglio davanti
    colore(40, 120, 220, 0.85).setFill()
    for j in 0..<3 {
        let w: CGFloat = j == 2 ? 200 : 300
        NSBezierPath(roundedRect: CGRect(x: 400, y: 560 - CGFloat(j) * 62, width: w, height: 26), xRadius: 13, yRadius: 13).fill()
    }
    // il segno di spunta in un cerchio verde, in basso a destra
    let cerchio = NSBezierPath(ovalIn: CGRect(x: 600, y: 196, width: 236, height: 236))
    NSGraphicsContext.saveGraphicsState()
    let o = NSShadow()
    o.shadowColor = colore(0, 40, 30, 0.30)
    o.shadowOffset = NSSize(width: 0, height: -6)
    o.shadowBlurRadius = 14
    o.set()
    colore(52, 199, 89).setFill()
    cerchio.fill()
    NSGraphicsContext.restoreGraphicsState()
    let spunta = NSBezierPath()
    spunta.move(to: NSPoint(x: 662, y: 318))
    spunta.line(to: NSPoint(x: 706, y: 272))
    spunta.line(to: NSPoint(x: 780, y: 366))
    spunta.lineWidth = 34
    spunta.lineCapStyle = .round
    spunta.lineJoinStyle = .round
    NSColor.white.setStroke()
    spunta.stroke()
}

// MARK: - lo sfondo del DMG (640×440 punti: le icone stanno a x 160 e 480, y 165 dall'alto; le guide sotto, y 360)

try disegna("sfondo-dmg.png", 640, 440) { tela in
    NSGradient(starting: colore(250, 251, 253), ending: colore(232, 238, 246))?.draw(in: tela, angle: -90)
    func scrivi(_ testo: String, _ centroX: CGFloat, _ yDallAlto: CGFloat, _ dimensione: CGFloat, _ peso: NSFont.Weight,
                _ tinta: NSColor) {
        let stile = NSMutableParagraphStyle()
        stile.alignment = .center
        let attributi: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: dimensione, weight: peso),
                                                        .foregroundColor: tinta, .paragraphStyle: stile]
        let s = NSAttributedString(string: testo, attributes: attributi)
        let misura = s.size()
        s.draw(in: CGRect(x: centroX - 300, y: tela.height - yDallAlto - misura.height / 2, width: 600, height: misura.height + 4))
    }
    scrivi("Riordino Backup", 320, 44, 24, .bold, colore(30, 40, 60))
    scrivi("Trascina l'icona nella cartella Applicazioni", 320, 82, 15, .regular, colore(60, 70, 90))
    // la freccia fra le due icone
    let y = tela.height - 165
    let freccia = NSBezierPath()
    freccia.move(to: NSPoint(x: 250, y: y))
    freccia.line(to: NSPoint(x: 382, y: y))
    freccia.lineWidth = 6
    freccia.lineCapStyle = .round
    colore(40, 120, 220).setStroke()
    freccia.stroke()
    let punta = NSBezierPath()
    punta.move(to: NSPoint(x: 394, y: y))
    punta.line(to: NSPoint(x: 370, y: y + 16))
    punta.line(to: NSPoint(x: 370, y: y - 16))
    punta.close()
    colore(40, 120, 220).setFill()
    punta.fill()
    scrivi("Prima di aprirlo la prima volta leggi «Come aprirlo la prima volta»:", 320, 262, 13, .medium, colore(60, 70, 90))
    scrivi("il Mac chiede una conferma, perché il programma non è firmato da Apple.", 320, 282, 13, .regular, colore(90, 100, 120))
}

print("Disegnati: icona-1024.png e sfondo-dmg.png in \(uscita.path)")
