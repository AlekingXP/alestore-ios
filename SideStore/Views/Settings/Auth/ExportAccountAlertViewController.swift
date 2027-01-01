//
//  ExportAccountAlertViewController.swift
//  SideStore
//
//  Created by Magesh K on 8/3/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import Foundation

class PaddedSecureTextField: UITextField {
    var padding = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        bounds.inset(by: padding)
    }

    override func placeholderRect(forBounds bounds: CGRect) -> CGRect {
        bounds.inset(by: padding)
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        bounds.inset(by: padding)
    }
}

class ExportAccountAlertViewController: UIViewController {
    let passwordTextField = PaddedSecureTextField()
    let repeatTextField = PaddedSecureTextField()
    let includePasswordButton = UIButton(type: .system)

    var isIncludePasswordChecked: Bool = false {
        didSet {
            updateButtonImage()
        }
    }
    
    private func updateButtonImage() {
        let configuration = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let imageName = isIncludePasswordChecked ? "checkmark.circle.fill" : "circle"
        let image = UIImage(systemName: imageName, withConfiguration: configuration)
        includePasswordButton.setImage(image, for: .normal)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // el archivo no se abre sin esta clave, y no se ve al escribirla: se pide dos veces
        for (campo, texto) in [(passwordTextField, NSLocalizedString("File Password", comment: "")), (repeatTextField, NSLocalizedString("Repeat the password", comment: ""))] {
            campo.isSecureTextEntry = true
            campo.placeholder = texto
            campo.borderStyle = .none
            #if !os(tvOS)
            campo.backgroundColor = .tertiarySystemFill
            #else
            campo.backgroundColor = UIColor.white.withAlphaComponent(0.15)
            #endif
            campo.layer.cornerRadius = 14
            campo.layer.masksToBounds = true
            campo.font = .systemFont(ofSize: 16)
            campo.autocapitalizationType = .none
            campo.autocorrectionType = .no
            NSLayoutConstraint.activate([
                campo.heightAnchor.constraint(equalToConstant: 44),
                campo.widthAnchor.constraint(equalToConstant: 240)
            ])
        }

        includePasswordButton.tintColor = .systemBlue
        includePasswordButton.imageView?.contentMode = .scaleAspectFit
        includePasswordButton.setContentHuggingPriority(.required, for: .horizontal)
        includePasswordButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            includePasswordButton.widthAnchor.constraint(equalToConstant: 24),
            includePasswordButton.heightAnchor.constraint(equalToConstant: 24)
        ])
        includePasswordButton.addTarget(self, action: #selector(toggleIncludePassword), for: .touchUpInside)
        updateButtonImage()
        
        let label = UILabel()
        label.text = NSLocalizedString("Include Account Password", comment: "")
        label.font = .systemFont(ofSize: 15)
        label.textColor = .label
        label.isUserInteractionEnabled = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleIncludePassword))
        label.addGestureRecognizer(tap)
        
        let checkboxStack = UIStackView(arrangedSubviews: [includePasswordButton, label])
        checkboxStack.axis = .horizontal
        checkboxStack.spacing = 8
        checkboxStack.alignment = .center
        // toda la fila se puede tocar, no solo el círculo
        label.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let mainStack = UIStackView(arrangedSubviews: [passwordTextField, repeatTextField, checkboxStack])
        mainStack.axis = .vertical
        mainStack.spacing = 10
        mainStack.alignment = .center
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        
        view.addSubview(mainStack)
        
        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            mainStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            mainStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            mainStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 8),
            mainStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -8)
        ])
        
        self.preferredContentSize = CGSize(width: 270, height: 168)
    }
    
    @objc func toggleIncludePassword() {
        isIncludePasswordChecked.toggle()
    }
}
