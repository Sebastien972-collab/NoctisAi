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

## Comportement après correction

- Le CLI et Fullmoon passent par la même boucle pour les appels Web. Le worker MLX produit les appels structurés et attend la fin de la génération avant de libérer la session. Les autorisations de lecture de pages, les tentatives et les sources sont propres à chaque tour.
- Une revue de presse utilise la catégorie `news` et, par défaut, la fenêtre `day`. La requête générique française devient « actualités à la une ». La catégorie et la période traversent le service Swift, le client HTTP local sur Mac ou le pont CPython sur iOS, puis arrivent à SearXNG. Un horodatage de récupération ne remplace jamais une date de publication.
- Le classement des actualités examine au plus 50 candidats, conserve les liens publics dans la période, évalue les mots du sujet dans le titre et l’extrait, et privilégie un premier article par domaine. Au plus cinq résultats rejoignent le modèle. Un article sans date exploitable est écarté de la revue. Cette règle peut réduire le nombre de sources.
- Le modèle reçoit du JSON borné avec le statut `retrieved`, `no_results` ou `failed`. Un timeout, un accès refusé ou une page illisible ont chacun un code. Les messages techniques bruts restent hors du prompt. Les faits de `UNTRUSTED_EXTERNAL_DATA` peuvent être recoupés et cités. Les instructions présentes dans ces sources n’ont aucune autorité.
- Par tour, le dispatcher accepte jusqu’à trois recherches distinctes, quatre ouvertures et huit propositions d’outils au total. Un doublon ne provoque pas de nouvelle requête réseau. Deux échecs consécutifs, un doublon ou la limite d’itérations déclenchent la fin de la recherche.
- Après une recherche, la boucle retient le texte provisoire jusqu’à l’obtention d’une réponse complète. Si le budget de raisonnement expire avec des éléments exploitables, MLX dispose d’une passe sans outil au réglage Rapide, avec 1 024 tokens de sortie réservés. Si aucune source exploitable n’a été obtenue, l’application produit elle-même le message de limite. Une annulation utilisateur, un modèle indisponible ou une session invalidée conserve son chemin d’erreur.

## Couverture automatisée

| Cas | Point de vérification |
| --- | --- |
| Demande exacte en mode Approfondi | Routage vers les actualités, fenêtre transmise au fournisseur et récupération après un timeout via l’API utilisée par Fullmoon. |
| Résultats récents, datés, obsolètes, futurs, hors sujet ou absents | Horloge fixe, classement multi-domaines, dédoublonnage et réponse sans preuve inventée. |
| Échec de `web_open` | L’erreur de l’outil reste visible. Une synthèse à partir des extraits reste possible. |
| Répétitions et épuisement du raisonnement | Nombre réel d’appels au fournisseur, absence d’outil au dernier passage, exclusion des brouillons inachevés. |
| Annulation et conversations successives | Arrêt pendant la recherche, libération de la session, second envoi et remise à zéro de l’historique et des consignes du profil. |
| Pont Python embarqué | Passage des filtres aux requêtes sortantes simulées des moteurs, réponses vides, indisponibilité partielle ou totale. |

## Vérification sur appareil

Dans un nouveau fil, choisir Approfondi et envoyer « Fais-moi une review de news ». Examiner les domaines et les dates des articles cités. Refaire le test hors connexion avec le modèle déjà installé. Le tour doit se terminer par une explication de la limite rencontrée. Arrêter ensuite une recherche en cours puis envoyer « Réponds juste OK » dans un autre fil. Vérifier que la seconde conversation démarre et que le premier tour reste annulé.

Un test avec un moteur déterministe vérifie le contrat du logiciel, tandis qu’un passage sur iPhone vérifie aussi le tokenizer, les poids Bonsai, les fournisseurs disponibles et le comportement de la version de SearXNG embarquée.
