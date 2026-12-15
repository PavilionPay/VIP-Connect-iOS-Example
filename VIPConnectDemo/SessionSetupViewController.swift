//
//  SessionSetupViewController.swift
//
//  Created by Pavilion Payments
//

import UIKit
import AuthenticationServices

/// Demonstrates how to integrate and use the VIP Connect SDK.
class SessionSetupViewController: UIViewController {
    
    @IBOutlet private var activityIndicator: UIActivityIndicatorView!
    @IBOutlet private var launchButton: UIButton!

    /// Chooses the patron for the next session: one already enrolled, or a new one who enrolls in the session.
    private let patronTypeControl = UISegmentedControl(items: ["Existing patron", "New patron"])

    private var selectedPatronType: PatronType {
        patronTypeControl.selectedSegmentIndex == 1 ? .new : .existing
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationController?.isNavigationBarHidden = true

        patronTypeControl.selectedSegmentIndex = 0
        patronTypeControl.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(patronTypeControl)
        NSLayoutConstraint.activate([
            patronTypeControl.centerXAnchor.constraint(equalTo: launchButton.centerXAnchor),
            patronTypeControl.bottomAnchor.constraint(equalTo: launchButton.topAnchor, constant: -32),
        ])
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hideIndicator()
    }
    
    @IBAction func launchVipSDK() {
        Task {
            // Steps to launch a VIP Connect session:
            //
            // 1. Initialize an VIP Connect session from a backend service
            // 2. Present the ASWebAuthenticationSession with the SDK url, passing the session id as a parameter
            
            do {
                let transactionType = "deposit" //can be "deposit" or "withdraw"
                
                showIndicator()
                let sessionId = try await OperatorServer.getPatronSession(patronType: selectedPatronType, transactionType: transactionType)
                hideIndicator()
                
                let url = OperatorServer.createPatronSessionUrl(transactionType: transactionType, sessionId: sessionId)
                
                // The callbackURLScheme should match the url sent as the `returnUrl` param during session creation,
                // and can be set by the operator at will.
                // This sample app uses the return url "closevip://done"; your app is free to use the same value or any
                // other you prefer.
                let vc = ASWebAuthenticationSession(url: url, callbackURLScheme: "closevip") { url, error in
                    if let e = error as? ASWebAuthenticationSessionError, e.code == ASWebAuthenticationSessionError.canceledLogin {
                        // session was cancelled by user, but transaction may still have completed successfully if the user cancelled
                        // the session after the transaction was complete.
                        return
                    }
                    
                    if url?.absoluteString.contains("done") == true {
                        // VIP Connect navigated to the return url, and the session was automatically dismissed.
                        // This happens after a finished transaction and also after the patron cancels in VIP Connect
                        // and taps "Continue", so it does not by itself mean a transaction was made.
                        print("VIP Connect session ended")
                    }
                }
                // Run the session in private (incognito) mode. An ephemeral session shares no cookies or website
                // data with Safari or with earlier sessions, so every patron starts from a clean browser and nothing
                // from VIP Connect or the bank sign-in is left behind when the session ends. It also removes the
                // system "Wants to Use ... to Sign In" prompt, which would otherwise appear before every transaction.
                // Returning from a bank's own app (app-to-app) and closing on the return URL work the same way.
                vc.prefersEphemeralWebBrowserSession = true
                vc.presentationContextProvider = self
                vc.start()
            } catch {
                let alert = UIAlertController(title: "Error Initializing Sesion", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .cancel, handler: { _ in
                    alert.dismiss(animated: true)
                }))
                hideIndicator()
                present(alert, animated: true)
            }
        }
    }
    
    private func showIndicator() {
        launchButton.isUserInteractionEnabled = false
        patronTypeControl.isEnabled = false
        activityIndicator.startAnimating()
    }
    
    private func hideIndicator() {
        launchButton.isUserInteractionEnabled = true
        patronTypeControl.isEnabled = true
        activityIndicator.stopAnimating()
    }
}

extension SessionSetupViewController: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        return ASPresentationAnchor()
    }
}
