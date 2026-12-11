library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

package qr_pkg is

    constant TAILLE_GRILLE   : integer := 25;
    constant TAILLE_SEQUENCE : integer := 352; -- 44 octets (Données + Reed-Solomon) en Version 2

    type t_couleur          is (VIDE, BLANC, NOIR);
    type t_grille           is array (0 to TAILLE_GRILLE - 1, 0 to TAILLE_GRILLE - 1) of t_couleur;
    type t_grille_bool      is array (0 to TAILLE_GRILLE - 1, 0 to TAILLE_GRILLE - 1) of boolean;
    type t_etapes_qr        is array (1 to 6) of t_grille;
    type t_sequence_donnees is array (0 to TAILLE_SEQUENCE - 1) of t_couleur;

    function verifier_masque(numero_masque : integer; ligne : integer; colonne : integer) return boolean;
    function calculer_bits_format(numero_masque : integer) return std_logic_vector;
    function slv_vers_sequence(vecteur_bits : std_logic_vector(TAILLE_SEQUENCE - 1 downto 0)) return t_sequence_donnees;
    function generer_etapes_qr(numero_masque : integer; sequence_codee : t_sequence_donnees) return t_etapes_qr;

end package qr_pkg;

package body qr_pkg is

    -- Convertit un bus brut de 352 bits ('1' = NOIR, '0' = BLANC) en t_sequence_donnees
    function slv_vers_sequence(vecteur_bits : std_logic_vector(TAILLE_SEQUENCE - 1 downto 0)) return t_sequence_donnees is
        variable seq : t_sequence_donnees;
    begin
        for i in 0 to TAILLE_SEQUENCE - 1 loop
            if vecteur_bits(i) = '1' then
                seq(i) := NOIR;
            else
                seq(i) := BLANC;
            end if;
        end loop;
        return seq;
    end function;

    function verifier_masque(numero_masque : integer; ligne : integer; colonne : integer) return boolean is
        variable produit : integer := ligne * colonne;
    begin
        case numero_masque is
            when 0 => return ((ligne + colonne) mod 2) = 0;
            when 1 => return (ligne mod 2) = 0;
            when 2 => return (colonne mod 3) = 0;
            when 3 => return ((ligne + colonne) mod 3) = 0;
            when 4 => return (((ligne / 2) + (colonne / 3)) mod 2) = 0;
            when 5 => return ((produit mod 2) + (produit mod 3)) = 0;
            when 6 => return (((produit mod 2) + (produit mod 3)) mod 2) = 0;
            when 7 => return ((((ligne + colonne) mod 2) + (produit mod 3)) mod 2) = 0;
            when others => return false;
        end case;
    end function;

    function calculer_bits_format(numero_masque : integer) return std_logic_vector is
        variable donnees_base : unsigned(14 downto 0);
        variable reste_div    : unsigned(14 downto 0);
        variable polynome     : unsigned(14 downto 0);
        variable resultat     : unsigned(14 downto 0);
        
        constant NIVEAU_CORRECTION_L : unsigned(1 downto 0)  := "01";
        constant POLYNOME_BCH        : unsigned(14 downto 0) := "000010100110111";
        constant MASQUE_FORMAT       : unsigned(14 downto 0) := "101010000010010";
    begin
        donnees_base := resize(NIVEAU_CORRECTION_L & to_unsigned(numero_masque mod 8, 3), 15);
        reste_div    := shift_left(donnees_base, 10);

        for index_bit in 14 downto 10 loop
            if reste_div(index_bit) = '1' then
                polynome  := shift_left(POLYNOME_BCH, index_bit - 10);
                reste_div := reste_div xor polynome;
            end if;
        end loop;

        resultat := (shift_left(donnees_base, 10) or reste_div) xor MASQUE_FORMAT;
        return std_logic_vector(resultat);
    end function;

    procedure dessiner_motif_detection(variable grille : inout t_grille; debut_ligne : integer; debut_colonne : integer) is
        variable ligne_actuelle   : integer;
        variable colonne_actuelle : integer;
    begin
        for decalage_l in -1 to 7 loop
            for decalage_c in -1 to 7 loop
                ligne_actuelle   := debut_ligne + decalage_l;
                colonne_actuelle := debut_colonne + decalage_c;

                if (ligne_actuelle >= 0 and ligne_actuelle < TAILLE_GRILLE) and
                   (colonne_actuelle >= 0 and colonne_actuelle < TAILLE_GRILLE) then

                    if decalage_l = -1 or decalage_l = 7 or decalage_c = -1 or decalage_c = 7 then
                        grille(ligne_actuelle, colonne_actuelle) := BLANC;
                    elsif decalage_l = 0 or decalage_l = 6 or decalage_c = 0 or decalage_c = 6 then
                        grille(ligne_actuelle, colonne_actuelle) := NOIR;
                    elsif decalage_l = 1 or decalage_l = 5 or decalage_c = 1 or decalage_c = 5 then
                        grille(ligne_actuelle, colonne_actuelle) := BLANC;
                    else
                        grille(ligne_actuelle, colonne_actuelle) := NOIR;
                    end if;

                end if;
            end loop;
        end loop;
    end procedure;

    procedure dessiner_motif_alignement(variable grille : inout t_grille) is
        constant CENTRE : integer := 18;
    begin
        for decalage_l in -2 to 2 loop
            for decalage_c in -2 to 2 loop
                if abs(decalage_l) = 2 or abs(decalage_c) = 2 then
                    grille(CENTRE + decalage_l, CENTRE + decalage_c) := NOIR;
                elsif decalage_l = 0 and decalage_c = 0 then
                    grille(CENTRE + decalage_l, CENTRE + decalage_c) := NOIR;
                else
                    grille(CENTRE + decalage_l, CENTRE + decalage_c) := BLANC;
                end if;
            end loop;
        end loop;
    end procedure;

    procedure dessiner_lignes_synchro(variable grille : inout t_grille) is
    begin
        for pos in 8 to TAILLE_GRILLE - 9 loop
            if (pos mod 2) = 0 then
                grille(6, pos) := NOIR;
                grille(pos, 6) := NOIR;
            else
                grille(6, pos) := BLANC;
                grille(pos, 6) := BLANC;
            end if;
        end loop;
    end procedure;

    function inverser_couleur(couleur : t_couleur) return t_couleur is
    begin
        if couleur = NOIR then
            return BLANC;
        else
            return NOIR;
        end if;
    end function;

    function generer_etapes_qr(numero_masque : integer; sequence_codee : t_sequence_donnees) return t_etapes_qr is
        variable etapes         : t_etapes_qr;
        variable grille_travail : t_grille := (others => (others => VIDE));
        variable est_reservee   : t_grille_bool;
        variable bits_format    : std_logic_vector(14 downto 0);
        variable couleur_bit    : t_couleur;

        variable droite         : integer;
        variable col_actuelle   : integer;
        variable lig_actuelle   : integer;
        variable vers_le_haut   : boolean;
        variable index_seq      : integer;

        type t_position is record
            ligne   : integer;
            colonne : integer;
        end record;
        type t_liste_positions is array (0 to 14) of t_position;

        constant POS_FORMAT_1 : t_liste_positions := (
            (0,8), (1,8), (2,8), (3,8), (4,8), (5,8), (7,8), (8,8),
            (8,7), (8,5), (8,4), (8,3), (8,2), (8,1), (8,0)
        );
        constant POS_FORMAT_2 : t_liste_positions := (
            (8,24), (8,23), (8,22), (8,21), (8,20), (8,19), (8,18), (8,17),
            (18,8), (19,8), (20,8), (21,8), (22,8), (23,8), (24,8)
        );
    begin
        -- Étape 1 : Motifs de détection
        dessiner_motif_detection(grille_travail, 0, 0);
        dessiner_motif_detection(grille_travail, 0, TAILLE_GRILLE - 7);
        dessiner_motif_detection(grille_travail, TAILLE_GRILLE - 7, 0);
        etapes(1) := grille_travail;

        -- Étape 2 : Motif d'alignement
        dessiner_motif_alignement(grille_travail);
        etapes(2) := grille_travail;

        -- Étape 3 : Lignes de synchronisation
        dessiner_lignes_synchro(grille_travail);
        etapes(3) := grille_travail;

        -- Réservation des emplacements des bits de format + module sombre fixe
        for i in 0 to 14 loop
            grille_travail(POS_FORMAT_1(i).ligne, POS_FORMAT_1(i).colonne) := BLANC;
            grille_travail(POS_FORMAT_2(i).ligne, POS_FORMAT_2(i).colonne) := BLANC;
        end loop;
        grille_travail(TAILLE_GRILLE - 8, 8) := NOIR;

        -- Mémorisation de toutes les cases réservées
        for l in 0 to TAILLE_GRILLE - 1 loop
            for c in 0 to TAILLE_GRILLE - 1 loop
                est_reservee(l, c) := (grille_travail(l, c) /= VIDE);
            end loop;
        end loop;

        -- Étape 4 : Ajout des bits de format
        bits_format := calculer_bits_format(numero_masque);
        for i in 0 to 14 loop
            if bits_format(i) = '1' then
                couleur_bit := NOIR;
            else
                couleur_bit := BLANC;
            end if;
            grille_travail(POS_FORMAT_1(i).ligne, POS_FORMAT_1(i).colonne) := couleur_bit;
            grille_travail(POS_FORMAT_2(i).ligne, POS_FORMAT_2(i).colonne) := couleur_bit;
        end loop;

        for l in 0 to TAILLE_GRILLE - 1 loop
            for c in 0 to TAILLE_GRILLE - 1 loop
                if grille_travail(l, c) = VIDE then
                    etapes(4)(l, c) := BLANC;
                else
                    etapes(4)(l, c) := grille_travail(l, c);
                end if;
            end loop;
        end loop;

        -- Étape 5 : Visualisation du masque seul
        for l in 0 to TAILLE_GRILLE - 1 loop
            for c in 0 to TAILLE_GRILLE - 1 loop
                if (not est_reservee(l, c)) and verifier_masque(numero_masque, l, c) then
                    etapes(5)(l, c) := NOIR;
                else
                    etapes(5)(l, c) := BLANC;
                end if;
            end loop;
        end loop;

        -- Étape 6 : Placement de sequence_codee en zigzag + XOR avec le masque
        etapes(6) := etapes(4);
        index_seq := 0;
        droite    := TAILLE_GRILLE - 1;

        while droite >= 1 loop
            if droite = 6 then
                droite := 5;
            end if;

            -- Même règle que qrcodegen.c : upward = ((right + 1) & 2) == 0
            vers_le_haut := (((droite + 1) mod 4) < 2);

            for vert in 0 to TAILLE_GRILLE - 1 loop
                if vers_le_haut then
                    lig_actuelle := TAILLE_GRILLE - 1 - vert;
                else
                    lig_actuelle := vert;
                end if;

                for j in 0 to 1 loop
                    col_actuelle := droite - j;

                    if not est_reservee(lig_actuelle, col_actuelle) then
                        if index_seq < TAILLE_SEQUENCE then
                            couleur_bit := sequence_codee(index_seq);
                            index_seq   := index_seq + 1;
                        else
                            couleur_bit := BLANC;
                        end if;

                        if verifier_masque(numero_masque, lig_actuelle, col_actuelle) then
                            couleur_bit := inverser_couleur(couleur_bit);
                        end if;

                        etapes(6)(lig_actuelle, col_actuelle) := couleur_bit;
                    end if;
                end loop;
            end loop;

            droite := droite - 2;
        end loop;

        return etapes;
    end function;

end package body qr_pkg;