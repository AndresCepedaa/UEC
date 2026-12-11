library IEEE;
use IEEE.std_logic_1164.ALL;
use IEEE.numeric_std.all;
use work.qr_pkg.all;

entity frame_composition is
    generic (
        G_HEADER_FILE : string := "SEH_QR_Code_Demo.txt"
    );
    port ( 
        clk          : in  std_logic;
        gpio_mask_in : in  std_logic_vector(31 downto 0); -- Relié directement à gpio_io_o[31:0] de l'AXI GPIO "mask"
        rst_n        : in  std_logic;
        pixel_x      : in  std_logic_vector(9 downto 0);
        pixel_y      : in  std_logic_vector(9 downto 0);
        ven          : in  std_logic;   
        VGA_R        : out std_logic_vector(3 downto 0);
        VGA_G        : out std_logic_vector(3 downto 0);
        VGA_B        : out std_logic_vector(3 downto 0)
    );
end frame_composition;

architecture Behavioral of frame_composition is

    component SinglePortROMFileInitGeneric is
        generic (
            G_MemoryWidth  : Integer;
            G_MemoryDepth  : Integer;
            G_AddressWidth : Integer;
            G_InitFileName : String
        );
        port (
            I_clk   : In  std_logic;
            I_en    : In  std_logic;
            I_addr  : In  std_logic_vector(G_AddressWidth - 1 Downto 0);
            O_dout  : Out std_logic_vector(G_MemoryWidth - 1 Downto 0)
        );
    end component;

    -- Registres internes de stockage des données reçues du PS (ARM)
    signal sw           : std_logic_vector(7 downto 0)   := (others => '0');
    signal reg_sequence : std_logic_vector(TAILLE_SEQUENCE - 1 downto 0) := (others => '0');
    signal strobe_prev  : std_logic := '0';

    -- Grille complète des 6 étapes stockée dans le FPGA
    signal seq_couleurs : t_sequence_donnees := (others => BLANC);
    signal C_STAGES     : t_etapes_qr := generer_etapes_qr(0, (others => BLANC));

    signal header_en    : std_logic;
    signal header_addr  : std_logic_vector(15 downto 0);
    signal header_dout  : std_logic_vector(23 downto 0);
    signal addr         : integer range 0 to 38400; 
    signal pixel_xd     : std_logic_vector(9 downto 0);
    signal pixel_yd     : std_logic_vector(9 downto 0);
    signal vend         : std_logic;  
    signal ep           : integer range 0 to 127 := 0;
    signal qr_rgb_d     : std_logic_vector(23 downto 0) := (others => '1');
    signal in_qr_zone   : std_logic := '0';
    signal mask_num     : integer range 0 to 7 := 0;
    signal scan_mode    : std_logic := '0';

    -- Mode "scan" (sw(7)='1' et sw /= x"FF") : QR final seul, grand, avec zone de silence
    -- 25 modules * 12 px = 300 px, centré dans la zone sous l'en-tête (60 px)
    constant SCAN_MOD  : integer := 12;
    constant SCAN_SIZE : integer := TAILLE_GRILLE * SCAN_MOD;   -- 300
    constant SCAN_X0   : integer := (640 - SCAN_SIZE) / 2;      -- 170
    constant SCAN_Y0   : integer := 60 + (420 - SCAN_SIZE) / 2; -- 120

begin

    -- 1. Décodage et mémorisation du bus 32 bits venant de l'AXI GPIO "mask"
    process(clk, rst_n)
        variable index_paquet : integer range 0 to 31;
    begin
        if rst_n = '0' then
            sw           <= (others => '0');
            reg_sequence <= (others => '0');
            strobe_prev  <= '0';
        elsif rising_edge(clk) then
            strobe_prev <= gpio_mask_in(30);

            if gpio_mask_in(31) = '0' then
                -- Mode masque : mémorise les 8 bits de sw
                sw <= gpio_mask_in(7 downto 0);
            else
                -- Mode séquence : capture les 16 bits sur front montant du strobe (bit 30)
                if gpio_mask_in(30) = '1' and strobe_prev = '0' then
                    index_paquet := to_integer(unsigned(gpio_mask_in(20 downto 16)));
                    if index_paquet <= 21 then
                        reg_sequence((index_paquet * 16) + 15 downto (index_paquet * 16)) <= gpio_mask_in(15 downto 0);
                    end if;
                end if;
            end if;
        end if;
    end process;

    -- 2. Conversion en t_sequence_donnees et sélection du numéro de masque (0..7)
    seq_couleurs <= slv_vers_sequence(reg_sequence);
    mask_num     <= 0 when sw = "11111111" else to_integer(unsigned(sw(2 downto 0)));
    scan_mode    <= '1' when (sw(7) = '1' and sw /= "11111111") else '0';

    -- 3. Calcul et stockage de la version finale complète dans C_STAGES(1..6) au début de chaque image
    process(clk)
    begin 
        if rising_edge(clk) then
            if unsigned(pixel_x) = 0 and unsigned(pixel_y) = 0 then
                C_STAGES <= generer_etapes_qr(mask_num, seq_couleurs);
            end if;
        end if;  
    end process;

    -- 4. ROM d'en-tête VGA
    img_rom : SinglePortROMFileInitGeneric
    generic map (
        G_MemoryWidth  => 24, 
        G_MemoryDepth  => 40960, 
        G_AddressWidth => 16, 
        G_InitFileName => G_HEADER_FILE
    )
    port map (
        I_clk  => clk,
        I_en   => header_en,
        I_addr => header_addr,
        O_dout => header_dout
    );

    header_addr <= std_logic_vector(to_unsigned(addr, 16));
    header_en   <= '1' when unsigned(pixel_y) < 60 and unsigned(pixel_x) < 640 else '0';

    process(clk, rst_n)
    begin
        if rst_n = '0' then
            addr <= 0;
        elsif rising_edge(clk) then
            if unsigned(pixel_y) < 60 and unsigned(pixel_x) < 640 then
                addr <= addr + 1;
            elsif unsigned(pixel_y) > 61 then
                addr <= 0;
            end if;
        end if;
    end process;

    process(clk, rst_n)
    begin
        if rst_n = '0' then
            pixel_yd <= (others => '0');
            pixel_xd <= (others => '0');
            vend     <= '0';
        elsif rising_edge(clk) then
            pixel_yd <= pixel_y;
            pixel_xd <= pixel_x;
            vend     <= ven;
        end if;
    end process;

    -- 5. Génération des pixels des 6 étapes QR sur l'écran VGA
    process(clk, rst_n)
        variable px, py       : unsigned(9 downto 0);
        variable rel_x, rel_y : unsigned(9 downto 0);
        variable mod_x, mod_y : integer range 0 to 24;
        variable stg_num      : integer range 0 to 6;
        variable cell         : t_couleur; 
    begin
        if rst_n = '0' then
            qr_rgb_d   <= x"FFFFFF";
            in_qr_zone <= '0';
            ep         <= 0;
        elsif rising_edge(clk) then
            px := unsigned(pixel_x);
            py := unsigned(pixel_y);

            if px = 0 and py = 0 then
                if sw = "11111111" then
                    if ep < 137 then
                        ep <= ep + 1;
                    else
                        ep <= 0;
                    end if;
                else
                    ep <= 0;
                end if;
            end if;

            stg_num := 0;
            rel_x   := (others => '0');
            rel_y   := (others => '0');

            if (py >= 60 and py < 260) then
                rel_y := py - 60;
                if (px >= 10 and px < 210) then
                    stg_num := 6; rel_x := px - 10;
                elsif (px >= 220 and px < 420) then
                    stg_num := 5; rel_x := px - 220;
                elsif (px >= 430 and px < 630) then
                    stg_num := 4; rel_x := px - 430;
                end if;
            elsif (py >= 270 and py < 470) then
                rel_y := py - 270;
                if (px >= 10 and px < 210) then
                    stg_num := 3; rel_x := px - 10;
                elsif (px >= 220 and px < 420) then
                    stg_num := 2; rel_x := px - 220;
                elsif (px >= 430 and px < 630) then
                    stg_num := 1; rel_x := px - 430;
                end if;
            end if;

            if scan_mode = '1' then
                -- QR final (étape 6) en grand, noir sur blanc pur, entouré de blanc
                if (to_integer(py) >= SCAN_Y0 and to_integer(py) < SCAN_Y0 + SCAN_SIZE) and
                   (to_integer(px) >= SCAN_X0 and to_integer(px) < SCAN_X0 + SCAN_SIZE) then
                    mod_x := (to_integer(px) - SCAN_X0) / SCAN_MOD;
                    mod_y := (to_integer(py) - SCAN_Y0) / SCAN_MOD;
                    in_qr_zone <= '1';
                    if C_STAGES(6)(mod_y, mod_x) = NOIR then
                        qr_rgb_d <= x"000000";
                    else
                        qr_rgb_d <= x"FFFFFF";
                    end if;
                else
                    in_qr_zone <= '0';
                    qr_rgb_d   <= x"FFFFFF";
                end if;
            elsif stg_num /= 0 then
                mod_x := to_integer(shift_right(rel_x, 3)); 
                mod_y := to_integer(shift_right(rel_y, 3)); 

                in_qr_zone <= '1';
                cell := C_STAGES(stg_num)(mod_y, mod_x);

                if sw /= "11111111" then
                    if cell = NOIR then 
                        qr_rgb_d <= x"000000";
                    else
                        qr_rgb_d <= x"00FFFF";
                    end if;
                else
                    if ep < 16 then
                        if cell = NOIR then qr_rgb_d <= x"0033FF"; else qr_rgb_d <= x"FFFF00"; end if;
                    elsif ep < 32 then
                        if cell = NOIR then qr_rgb_d <= x"FF00FF"; else qr_rgb_d <= x"00FF00"; end if;
                    elsif ep < 48 then
                        if cell = NOIR then qr_rgb_d <= x"4400AA"; else qr_rgb_d <= x"00FFFF"; end if;
                    elsif ep < 64 then
                        if cell = NOIR then qr_rgb_d <= x"FF0033"; else qr_rgb_d <= x"00FF88"; end if;
                    elsif ep < 80 then
                        if cell = NOIR then qr_rgb_d <= x"000000"; else qr_rgb_d <= x"FF00AA"; end if;
                    elsif ep < 96 then
                        if cell = NOIR then qr_rgb_d <= x"FF5500"; else qr_rgb_d <= x"00EEFF"; end if;
                    elsif ep < 112 then
                        if cell = NOIR then qr_rgb_d <= x"88FF00"; else qr_rgb_d <= x"DD00FF"; end if;
                    else
                        if cell = NOIR then qr_rgb_d <= x"EEFF00"; else qr_rgb_d <= x"000088"; end if;
                    end if;
                end if;
            else
                in_qr_zone <= '0';
                qr_rgb_d   <= x"FFFFFF";
            end if;
        end if;
    end process;

    -- 6. Multiplexeur final de sortie VGA
    process(pixel_yd, pixel_xd, vend, header_dout, in_qr_zone, qr_rgb_d)
    begin 
        if vend = '1' then
            if unsigned(pixel_yd) < 60 and unsigned(pixel_xd) < 640 then
                VGA_R <= header_dout(23 downto 20);
                VGA_G <= header_dout(15 downto 12);
                VGA_B <= header_dout(7 downto 4);
            elsif in_qr_zone = '1' then
                VGA_R <= qr_rgb_d(23 downto 20);
                VGA_G <= qr_rgb_d(15 downto 12);
                VGA_B <= qr_rgb_d(7 downto 4);
            else
                VGA_R <= (others => '1');
                VGA_G <= (others => '1');
                VGA_B <= (others => '1');
            end if;
        else
            VGA_R <= (others => '0');
            VGA_G <= (others => '0');
            VGA_B <= (others => '0');
        end if;
    end process;
   
end Behavioral;