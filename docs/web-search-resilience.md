# Audit de la recherche d’actualités

## Cas observé

Sur iOS, la demande « Fais-moi une review de news » en mode Approfondi pouvait enchaîner des recherches, proposer des vidéos anciennes puis se terminer sur une erreur de génération après l’ouverture d’un lien.

## Révision et chemins d’exécution avant correction

Le projet Xcode Fullmoon référençait `feat/adaptive-inference`. Son `Package.resolved` et son checkout de validation contenaient tous deux `ac2e03b85a7fe7e39c8ad19eec13a448d3480244`. Le workspace `Fullmoon-Local.xcworkspace` utilisait le package voisin, qui était sur `a65375f` avec des modifications locales au moment de l’audit. Les sources de travail ayant servi au correctif sont les branches principales des deux dépôts.

| Composant | Comportement observé avant correction |
| --- | --- |
| Fullmoon iOS et macOS | Le ViewModel crée un `MLXModelService` et appelle `withResponseEvents`. iOS utilise Bonsai et le pont Python embarqué. macOS utilise GPT-OSS et le service SearXNG local. |
| `MLXChatSession` et `ModelSessionWorker` | Le chemin direct de Fullmoon confiait l’exécution des outils à MLX. Une exception du dispatcher pouvait sortir du flux de génération. Le worker propose aussi un mode structuré qui remonte les appels au client agentique. |
| `AgentLoop` | Le CLI et l’API `IOSModelService` utilisaient le mode structuré. Les limites d’itérations ou de génération pouvaient terminer le tour avant qu’un texte de synthèse soit produit. |
| `WebToolDispatcher` | L’ouverture d’une page dépend de son autorisation dans le tour et de la réussite de son chargement. Les appelants traitaient différemment une même erreur Web. |
| `IOSWebSearchService` et `ios_searxng.py` | Le pont ne transmettait que la requête. La plage temporelle n’arrivait pas à SearXNG et seuls des moteurs généralistes étaient activés. |

## Vérification sur appareil

Dans un nouveau fil, choisir Approfondi et envoyer « Fais-moi une review de news ». Examiner les domaines et les dates des articles cités. Refaire le test hors connexion avec le modèle déjà installé. Le tour doit se terminer par une explication de la limite rencontrée. Arrêter ensuite une recherche en cours puis envoyer « Réponds juste OK » dans un autre fil. Vérifier que la seconde conversation démarre et que le premier tour reste annulé.

Un test avec un moteur déterministe vérifie le contrat du logiciel, tandis qu’un passage sur iPhone vérifie aussi le tokenizer, les poids Bonsai, les fournisseurs disponibles et le comportement de la version de SearXNG embarquée.
