//
//  MarcaDeInforme.swift
//  AleStore
//

#if !os(tvOS)
import SwiftUI
import UIKit

/// La marca fija de cada app en «Mis apps»: dice cómo quedó lo último que se firmó y abre su informe. El aviso que salta al terminar se va, y esto no.
final class MarcaDeInforme: UIButton
{
    fileprivate static let marcas = Firma.Marcas(Firma.informes)

    private let circulo = UIView()
    private let dibujo = UIImageView()
    private lazy var ancho = self.circulo.widthAnchor.constraint(equalToConstant: 26)

    override init(frame: CGRect)
    {
        super.init(frame: frame)

        self.translatesAutoresizingMaskIntoConstraints = false
        self.circulo.translatesAutoresizingMaskIntoConstraints = false
        self.dibujo.translatesAutoresizingMaskIntoConstraints = false

        // con su propio fondo: el de la fila es del color de cada app, y encima de algunos no se vería
        self.circulo.isUserInteractionEnabled = false
        self.circulo.backgroundColor = .settingsBackground
        self.circulo.layer.borderColor = UIColor.white.cgColor
        self.circulo.layer.borderWidth = 1.5
        self.addSubview(self.circulo)
        self.circulo.addSubview(self.dibujo)

        NSLayoutConstraint.activate([
            // 44 puntos para el dedo, aunque lo que se ve sea más pequeño
            self.widthAnchor.constraint(equalToConstant: 44),
            self.heightAnchor.constraint(equalToConstant: 44),
            self.ancho,
            self.circulo.heightAnchor.constraint(equalTo: self.circulo.widthAnchor),
            self.circulo.centerXAnchor.constraint(equalTo: self.centerXAnchor),
            self.circulo.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.dibujo.centerXAnchor.constraint(equalTo: self.circulo.centerXAnchor),
            self.dibujo.centerYAnchor.constraint(equalTo: self.circulo.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate func pintar(_ marca: Firma.Marca, de app: String)
    {
        // crece con la letra del iPhone, hasta donde cabe en la fila
        let medida = min(UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 26), 36)
        self.ancho.constant = medida
        self.circulo.layer.cornerRadius = medida / 2

        // que la firma esté bien no dice que la app funcione: esa no lleva un visto, solo la hoja de su informe
        let nombre: String
        switch marca.resumen
        {
        case .verificado: nombre = "doc.text"
        case .pendiente: nombre = "questionmark"
        case .advertencias: nombre = "exclamationmark"
        case .bloqueado: nombre = "xmark"
        }
        self.dibujo.image = UIImage(systemName: nombre, withConfiguration: UIImage.SymbolConfiguration(pointSize: medida / 2, weight: .bold))
        self.dibujo.tintColor = marca.resumen == .verificado ? .white : UIColor(EstadoDeFirma.color(marca.resumen))

        let frase = marca.esIntento ? NSLocalizedString("The last attempt to sign %@ wasn't installed. Open its report", comment: "") : NSLocalizedString("Signing report of %@", comment: "")
        self.accessibilityLabel = String(format: frase, app)
        self.accessibilityValue = EstadoDeFirma.texto(marca.resumen)
    }
}

extension InstalledAppCollectionViewCell
{
    /// Pone la marca del informe de esta app, o la quita si no tiene. La misma celda sirve para muchas apps.
    func mostrarMarca(de installedApp: InstalledApp, destino: Any, accion: Selector)
    {
        let puesta = self.bannerView.subviews.lazy.compactMap { $0 as? MarcaDeInforme }.first
        self.bannerView.accessibilityElements?.removeAll { $0 is MarcaDeInforme }
        guard let marca = MarcaDeInforme.marcas.de(installedApp.resignedBundleIdentifier) else
        {
            puesta?.isHidden = true
            return
        }

        let boton = puesta ?? MarcaDeInforme(frame: .zero)
        if puesta == nil
        {
            self.bannerView.addSubview(boton)
            NSLayoutConstraint.activate([
                boton.centerXAnchor.constraint(equalTo: self.bannerView.iconImageView.trailingAnchor, constant: -4),
                boton.centerYAnchor.constraint(equalTo: self.bannerView.iconImageView.bottomAnchor, constant: -8)
            ])
            boton.addTarget(destino, action: accion, for: .primaryActionTriggered)
        }
        boton.isHidden = false
        boton.pintar(marca, de: installedApp.name)
        self.bannerView.accessibilityElements?.append(boton)
    }
}
#endif
