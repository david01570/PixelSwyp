import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple Intelligence : gratuit, sans clé.
/// - « Sur l'iPhone » : modèle local (iOS 26+), fonctionne hors ligne.
/// - « Private Cloud Compute » : modèle plus grand sur les serveurs d'Apple (iOS 27+), gratuit
///   dans la limite d'un quota fixé par Apple.
/// Le modèle tourne dans un processus du système : la mémoire du clavier n'est pas touchée.
public enum AppleModel: String, CaseIterable, Sendable {
    case privateCloud = "private-cloud"
    case onDevice = "on-device"

    public var displayName: String {
        switch self {
        case .privateCloud: tr("Private Cloud Compute")
        case .onDevice: tr("Sur l'iPhone (hors ligne)")
        }
    }

    /// Private Cloud Compute exige l'entitlement `com.apple.developer.private-cloud-compute`,
    /// accordé par Apple sur demande. Sans lui, iOS annonce quand même le modèle « disponible »,
    /// puis FoundationModels plante sur une assertion (crash du clavier, impossible à intercepter).
    /// À passer à `true` seulement une fois l'entitlement obtenu et ajouté aux deux cibles.
    public static let hasPrivateCloudEntitlement = false

    /// Modèles réellement utilisables par Swyp.
    public static var usable: [AppleModel] {
        hasPrivateCloudEntitlement ? allCases : [.onDevice]
    }

    /// Modèle enregistré → modèle utilisable (un ancien « private-cloud » devient « Sur l'iPhone »).
    public static func resolve(_ raw: String) -> AppleModel {
        guard let model = AppleModel(rawValue: raw), usable.contains(model) else { return .onDevice }
        return model
    }
}

public enum AppleIntelligenceClient {
    /// nil si le modèle est utilisable, sinon la raison à afficher.
    public static func unavailabilityReason(_ model: AppleModel) -> String? {
        #if canImport(FoundationModels)
        switch model {
        case .onDevice:
            guard #available(iOS 26.0, *) else { return tr("Nécessite iOS 26 ou plus récent.") }
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return tr("Cet iPhone ne prend pas en charge Apple Intelligence.")
            case .unavailable(.appleIntelligenceNotEnabled): return tr("Activez Apple Intelligence dans Réglages › Apple Intelligence et Siri.")
            case .unavailable(.modelNotReady): return tr("Le modèle d'Apple Intelligence se télécharge encore. Réessayez plus tard.")
            case .unavailable: return tr("Apple Intelligence est indisponible pour le moment.")
            }
        case .privateCloud:
            // Ne jamais toucher à l'API sans l'entitlement : c'est elle qui fait planter le clavier.
            guard AppleModel.hasPrivateCloudEntitlement else {
                return tr("Nécessite une autorisation spéciale d'Apple que Swyp n'a pas.")
            }
            #if HAS_IOS27_SDK
            guard #available(iOS 27.0, *) else { return tr("Nécessite iOS 27 ou plus récent.") }
            let pcc = PrivateCloudComputeLanguageModel()
            switch pcc.availability {
            case .available:
                if pcc.quotaUsage.isLimitReached {
                    let reset = pcc.quotaUsage.resetDate.map {
                        tr(" Retour le \($0.formatted(date: .abbreviated, time: .shortened)).")
                    } ?? ""
                    return tr("Quota gratuit d'Apple atteint.\(reset) Utilisez le modèle « Sur l'iPhone » en attendant.")
                }
                return nil
            case .unavailable(.deviceNotEligible): return tr("Cet iPhone ne prend pas en charge Private Cloud Compute.")
            case .unavailable: return tr("Private Cloud Compute n'est pas prêt. Vérifiez qu'Apple Intelligence est activé.")
            }
            #else
            return tr("Nécessite iOS 27 ou plus récent.")
            #endif
        }
        #else
        return tr("Apple Intelligence n'est pas disponible dans cette version.")
        #endif
    }

    public static func stream(model: AppleModel, action: AIAction, text: String, preferences: String = "",
                              onText: @escaping @MainActor (String) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        if let reason = unavailabilityReason(model) { throw AIError.stream(reason) }
        guard #available(iOS 26.0, *) else { throw AIError.stream(tr("Nécessite iOS 26.")) }
        do {
            return try await generate(model: model, instructions: AIRequest.toneInstructions(action, language: AIRequest.toneLanguage(action, text: text), preferences: preferences),
                                      prompt: AIRequest.userMessage(action: action, text: text),
                                      onText: onText)
        } catch let error as AIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AIError.stream(message(for: error))
        }
        #else
        throw AIError.stream(tr("Apple Intelligence n'est pas disponible dans cette version."))
        #endif
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func generate(model: AppleModel, instructions: String, prompt: String,
                                 onText: @escaping @MainActor (String) -> Void) async throws -> String {
        let session: LanguageModelSession
        switch model {
        case .onDevice:
            // Garde-fous adaptés à la transformation d'un texte fourni par l'utilisateur.
            let local = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
            session = LanguageModelSession(model: local, instructions: instructions)
        case .privateCloud:
            guard AppleModel.hasPrivateCloudEntitlement else { throw AIError.stream(tr("Private Cloud Compute indisponible.")) }
            #if HAS_IOS27_SDK
            guard #available(iOS 27.0, *) else { throw AIError.stream(tr("Nécessite iOS 27.")) }
            session = LanguageModelSession(model: PrivateCloudComputeLanguageModel(), instructions: instructions)
            #else
            throw AIError.stream(tr("Nécessite iOS 27."))
            #endif
        }
        var result = ""
        for try await snapshot in session.streamResponse(to: prompt) {
            try Task.checkCancellation()
            result = snapshot.content
            await onText(result)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func message(for error: Error) -> String {
        #if HAS_IOS27_SDK
        if #available(iOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .refusal, .guardrailViolation:
                return tr("Apple Intelligence a refusé ce texte (filtres de sécurité).")
            case .rateLimited:
                return tr("Trop de demandes à Apple Intelligence. Réessayez dans un instant.")
            case .contextSizeExceeded:
                return tr("Texte trop long pour ce modèle. Sélectionnez une partie.")
            case .unsupportedLanguageOrLocale:
                return tr("Langue non prise en charge par Apple Intelligence.")
            case .timeout:
                return tr("Délai dépassé. Réessayez.")
            default:
                break
            }
        }
        #endif
        return tr("Apple Intelligence : \(error.localizedDescription)")
    }
    #endif
}
