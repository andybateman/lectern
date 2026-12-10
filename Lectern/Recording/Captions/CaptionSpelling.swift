//
//  CaptionSpelling.swift
//  Lectern
//
//  British spelling for the words the English speech model writes the American
//  way. The words are listed, not worked out from their endings, so that "size",
//  "doctor" and "enter" are left alone. Words with a British sense of their own
//  are left out: "program", "license", "practice", "tire", "check", and "meter"
//  unless it follows a number.
//

import Foundation

nonisolated enum CaptionSpelling {
    /// A recognised word in British spelling, with its punctuation and capitals.
    ///
    /// - Parameters:
    ///   - startsSentence: A capital at the start of a sentence says nothing.
    ///     Anywhere else it marks a name, which keeps its own spelling.
    ///   - previous: The word before.
    static func british(_ text: String, startsSentence: Bool = true, previous: String? = nil) -> String {
        if !startsSentence, text.first(where: \.isLetter)?.isUppercase == true {
            return text
        }
        let followsNumber = previous?.contains(where: \.isNumber) == true

        var result = ""
        var letters = ""
        func finishWord() {
            result += converted(letters, followsNumber: followsNumber)
            letters = ""
        }
        for character in text {
            if character.isLetter {
                letters.append(character)
            } else {
                finishWord()
                result.append(character)
            }
        }
        finishWord()
        return result
    }

    private static func converted(_ word: String, followsNumber: Bool) -> String {
        let lowercased = word.lowercased()
        var british = table[lowercased]
        if british == nil, followsNumber, lowercased == "meter" || lowercased == "meters" {
            british = lowercased == "meter" ? "metre" : "metres"
        }
        guard let british else { return word }

        if word.count > 1, word == word.uppercased() {
            return british.uppercased()
        }
        if word.first?.isUppercase == true {
            return british.prefix(1).uppercased() + british.dropFirst()
        }
        return british
    }

    private static func list(_ words: String) -> [String] {
        words.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// American spelling to British, in lower case.
    static let table: [String: String] = {
        var table: [String: String] = [:]

        func add(_ stems: [String], _ endings: [(String, String)]) {
            for stem in stems {
                for (american, british) in endings {
                    table[stem + american] = stem + british
                }
            }
        }

        // organize, organisation
        let ise = list("""
            agon alphabet antagon anonym apolog appet author bapt brutal capital categor central character
            civil commercial computer concept conceptual container context contextual critic crystall custom
            decentral demoral desensit destabil digit disorgan dramat econom emphas empath energ equal evangel
            external familiar fantas fertil final formal fossil galvan general global harmon homogen hospital
            human hypnot hypothes ideal immobil immun incentiv individual industrial initial institutional
            internal italic item jeopard journal legal legitim liberal local magnet marginal material maxim
            mechan memor mesmer metabol miniatur minim mobil modern modular monet monopol moral motor
            national natural neutral normal optim organ ostrac oxid pasteur patron penal personal philosoph
            plagiar polar popular pressur priorit privat public random rational real recogn regular
            reorgan repriorit revital revolution sanit scrutin sensit serial social special stabil
            standard steril stigmat subsid summar symbol sympath synchron synthes tantal terror theor token
            traumat trivial tyrann unauthor union unrecogn urban util vandal vapor verbal victim virtual
            visual vocal weapon western
            """)
        add(ise, [
            ("ize", "ise"), ("izes", "ises"), ("ized", "ised"), ("izing", "ising"), ("izer", "iser"),
            ("izers", "isers"), ("ization", "isation"), ("izations", "isations"),
            ("izational", "isational"), ("izable", "isable")
        ])

        // analyze
        add(list("analy breathaly cataly electroly paraly"), [
            ("ze", "se"), ("zes", "ses"), ("zed", "sed"), ("zing", "sing"), ("zer", "ser"), ("zers", "sers")
        ])

        // color. Not "humorous", "honorary" or "vigorous", which keep "or".
        let our = list("""
            arm ard behavi cand clam col demean endeav fav ferv flav harb hon hum lab neighb od parl rig
            rum sav splend tum val vap vig misbehavi dishon discol unfav
            """)
        add(our, [
            ("or", "our"), ("ors", "ours"), ("ored", "oured"), ("oring", "ouring"), ("orer", "ourer"),
            ("orers", "ourers"), ("orful", "ourful"), ("orfully", "ourfully"), ("orable", "ourable"),
            ("orably", "ourably"), ("orless", "ourless"), ("orhood", "ourhood"), ("orhoods", "ourhoods"), ("orite", "ourite"), ("orites", "ourites"),
            ("oritism", "ouritism"), ("ory", "oury")
        ])
        add(["behavi", "misbehavi"], [("oral", "oural"), ("orally", "ourally")])

        // center
        let re = list("cent epicent theat lit millilit fib calib kilomet centimet millimet somb spect lust meag sab")
        add(re, [("er", "re"), ("ers", "res")])
        add(["cent"], [("ered", "red"), ("ering", "ring")])

        // catalog
        add(list("catalog dialog analog monolog epilog"), [
            ("", "ue"), ("s", "ues"), ("ed", "ued"), ("ing", "uing")
        ])

        // defense
        add(list("defen offen preten"), [("se", "ce"), ("ses", "ces"), ("seless", "celess")])

        // traveled
        let doubled = list("""
            bevel cancel channel counsel dial duel equal fuel funnel initial jewel label level libel marvel
            model panel pedal quarrel refuel relabel remodel rival shovel signal snorkel spiral total towel
            travel tunnel unlabel unravel
            """)
        add(doubled, [("ed", "led"), ("ing", "ling"), ("er", "ler"), ("ers", "lers")])

        // fulfill
        add(list("enrol fulfil distil instil appal"), [("l", ""), ("ls", "s"), ("lment", "ment"), ("lments", "ments")])

        let others = list("""
            counselor:counsellor counselors:counsellors installment:instalment installments:instalments
            skillful:skilful skillfully:skilfully willful:wilful gray:grey grays:greys grayed:greyed
            grayscale:greyscale aluminum:aluminium jewelry:jewellery cozy:cosy skeptic:sceptic
            skeptics:sceptics skeptical:sceptical skeptically:sceptically skepticism:scepticism
            mustache:moustache maneuver:manoeuvre maneuvers:manoeuvres maneuvered:manoeuvred
            maneuvering:manoeuvring pajamas:pyjamas plow:plough plows:ploughs plowed:ploughed
            plowing:ploughing mom:mum moms:mums artifact:artefact artifacts:artefacts judgment:judgement
            judgments:judgements acknowledgment:acknowledgement acknowledgments:acknowledgements
            aging:ageing likable:likeable sizable:sizeable pediatric:paediatric pediatrics:paediatrics
            orthopedic:orthopaedic anemia:anaemia leukemia:leukaemia estrogen:oestrogen
            anesthetic:anaesthetic anesthetics:anaesthetics anesthesia:anaesthesia
            hemorrhage:haemorrhage hemoglobin:haemoglobin archeology:archaeology diarrhea:diarrhoea
            humor:humour odor:odour
            """)
        for pair in others {
            let words = pair.split(separator: ":").map(String.init)
            table[words[0]] = words[1]
        }

        return table
    }()
}
