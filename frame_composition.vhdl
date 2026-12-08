library IEEE;
use IEEE.std_logic_1164.ALL;
use IEEE.numeric_std.all;

-------------------------------------------------------------------------------
-- Frame composition
--
-- Generates the colour of the pixel at position (pixel_x, pixel_y).
-- All signals are synchronous to clk (25 MHz pixel clock).
-------------------------------------------------------------------------------
entity frame_composition is
    generic (
        -- Header memory initialization file. create_project.tcl sets this
        -- generic to the absolute path of src/SEH_QR_Code_Demo.txt, so that
        -- synthesis and simulation find the file. If you move the project,
        -- update the parameter of the block design cell (or set it in your
        -- testbench when you simulate this module on its own).
        G_HEADER_FILE : string := "SEH_QR_Code_Demo.txt"
    );
    port ( clk     : in  std_logic;                     -- pixel clock (25 MHz)
           rst_n   : in  std_logic;                     -- reset, active low (from proc_sys_reset)
           pixel_x : in  std_logic_vector(9 downto 0);  -- column of the current pixel (from vga_timing)
           pixel_y : in  std_logic_vector(9 downto 0);  -- line of the current pixel (from vga_timing)
           ven     : in  std_logic;   
           VGA_R   : out std_logic_vector(3 downto 0);  -- red   (4 bits per channel on the ZedBoard)
           VGA_G   : out std_logic_vector(3 downto 0);  -- green
           VGA_B   : out std_logic_vector(3 downto 0)   -- blue
    );
end frame_composition;

architecture Behavioral of frame_composition is

    -- Component Declaration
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


    -- Header memory interface
    signal header_en   : std_logic;
    signal header_addr : std_logic_vector(15 downto 0);
    signal header_dout : std_logic_vector(23 downto 0); -- 24-bit RGB, red in the most significant byte
    signal addr : integer range 0 to 38400; 
    signal pixel_xd : std_logic_vector(9 downto 0);  -- column of the current pixel (from vga_timing)
    signal pixel_yd : std_logic_vector(9 downto 0);  -- line of the current pixel (from vga_timing)
    signal vend     : std_logic;  

    -- QR Matrix & Region signals (200x200 px = 25x25 modules of 8x8 px)
    signal box_x : unsigned(9 downto 0);
    signal box_y : unsigned(9 downto 0);
    signal mod1_x : integer range 0 to 31;
    signal mod1_y : integer range 0 to 31;
    signal is_finder_box1 : boolean;

    -- Function to determine if a (mod_x, mod_y) module belongs to a Finder Pattern (7x7)
    function is_finder(x : integer; y : integer) return boolean is
    variable lx, ly : integer;
    begin
        -- Top-Left Finder: x in [0..6], y in [0..6]
        if (x >= 0 and x <= 6 and y >= 0 and y <= 6) then
            lx := x;
            ly := y;
        -- Top-Right Finder: x in [18..24], y in [0..6]
        elsif (x >= 18 and x <= 24 and y >= 0 and y <= 6) then
            lx := x - 18;
            ly := y;
        -- Bottom-Left Finder: x in [0..6], y in [18..24]
        elsif (x >= 0 and x <= 6 and y >= 18 and y <= 24) then
            lx := x;
            ly := y - 18;
        else
            return false;
        end if;

        -- Local 7x7 Finder pattern check:
        -- Outer 7x7 border (lx=0,6 or ly=0,6) OR inner 3x3 core (lx in 2..4 and ly in 2..4)
        if (lx = 0 or lx = 6 or ly = 0 or ly = 6) or
        (lx >= 2 and lx <= 4 and ly >= 2 and ly <= 4) then
            return true;  -- Black module
        else
            return false; -- White ring module
        end if;
    end function;

begin

    -- Header ROM Instantiation
    img_rom : SinglePortROMFileInitGeneric
    generic map (G_MemoryWidth => 24, G_MemoryDepth => 40960, G_AddressWidth => 16, G_InitFileName => G_HEADER_FILE)
    port map (
        I_clk  => clk,
        I_en   => header_en,
        I_addr => header_addr,
        O_dout => header_dout
    );
     
    -- TODO: drive header_en and header_addr, and compose VGA_R, VGA_G and VGA_B.
    -- The placeholder below keeps the screen black.

   header_addr <= std_logic_vector(to_unsigned(addr, 16));

    process(clk, rst_n)
    begin
        if rst_n = '0' then
            addr <= 0;
        elsif rising_edge (clk) then
            if unsigned(pixel_y) < 60 and unsigned(pixel_x) < 640 then
                 addr<=addr+1;
            elsif unsigned(pixel_y) > 61 then
                addr<=0;
            end if;
         end if;
    end process;


    process(clk, rst_n)
    begin
        if rst_n = '0' then
            pixel_yd <= (others => '0');
            pixel_xd <= (others => '0');
            vend <= '0';
        elsif rising_edge (clk) then
            pixel_yd <= pixel_y;
            pixel_xd <= pixel_x;
            vend <= ven;
         end if;
    end process;

    header_en <= '1' when unsigned(pixel_y) < 60 and unsigned(pixel_x) < 640 else '0';

    -- Module index (0 to 24) = offset / 8 (bits 7 downto 3)
    --mod1_x <= to_integer(box_x(7 downto 3));
    --mod1_y <= to_integer(box_y(7 downto 3));
    mod_x <= to_integer(box_x) / 8;
    mod_y <= to_integer(box_y) / 8;
    -- Check if current module in Box 1 is a black finder block
    is_finder_box1 <= is_finder(mod1_x, mod1_y);

    process (pixel_yd, pixel_xd, vend, header_dout, is_finder_box1)
    begin 
      if vend = '1' then
      
          -- Top Banner (ROM)
          if unsigned(pixel_yd) < 60 and unsigned(pixel_xd) < 640 then
              VGA_R <= header_dout(23 downto 20);
              VGA_G <= header_dout(15 downto 12);
              VGA_B <= header_dout(7 downto 4);

          -- Box 1 (Row 1, Col 1): QR Stage 1 -> Finder Patterns
          elsif unsigned(pixel_yd) >= 60 and unsigned(pixel_yd) < 260 and
                unsigned(pixel_xd) >= 10 and unsigned(pixel_xd) < 210 then
            -- Coordinate mapping for Box 1 (X in [10..209], Y in [60..259] -> 200x200 px)
                box_x <= unsigned(pixel_xd) - 10;
                box_y <= unsigned(pixel_yd) - 60;
              if is_finder_box1 then
                  -- Black module
                  VGA_R <= (others => '0');
                  VGA_G <= (others => '0');
                  VGA_B <= (others => '0');
              else
                  -- White background / quiet zone
                  VGA_R <= (others => '1');
                  VGA_G <= (others => '1');
                  VGA_B <= (others => '1');
              end if;

          -- Box 2 (Row 1, Col 2): Green placeholder
          elsif unsigned(pixel_yd) >= 60 and unsigned(pixel_yd) < 260 and
                unsigned(pixel_xd) >= 220 and unsigned(pixel_xd) < 420 then
                box_x <= unsigned(pixel_xd) - 220;
                box_y <= unsigned(pixel_yd) - 60;
              VGA_R <= (others => '0');
              VGA_G <= (others => '1');
              VGA_B <= (others => '0');

          -- Box 3 (Row 1, Col 3): Blue placeholder
          elsif unsigned(pixel_yd) >= 60 and unsigned(pixel_yd) < 260 and
                unsigned(pixel_xd) >= 430 and unsigned(pixel_xd) < 630 then
                box_y <= unsigned(pixel_yd) - 60;
                box_x <= unsigned(pixel_xd) - 430;
              VGA_R <= (others => '0');
              VGA_G <= (others => '0');
              VGA_B <= (others => '1');

          -- Box 4 (Row 2, Col 1): Green placeholder
          elsif unsigned(pixel_yd) >= 270 and unsigned(pixel_yd) < 470 and
                unsigned(pixel_xd) >= 10 and unsigned(pixel_xd) < 210 then
                box_y <= unsigned(pixel_yd) - 270;
                box_x <= unsigned(pixel_xd) - 10;
              VGA_R <= (others => '0');
              VGA_G <= (others => '1');
              VGA_B <= (others => '0');

          -- Box 5 (Row 2, Col 2): Blue placeholder
          elsif unsigned(pixel_yd) >= 270 and unsigned(pixel_yd) < 470 and
                unsigned(pixel_xd) >= 220 and unsigned(pixel_xd) < 420 then
                box_y <= unsigned(pixel_yd) - 270;
                box_x <= unsigned(pixel_xd) - 220;
              VGA_R <= (others => '0');
              VGA_G <= (others => '0');
              VGA_B <= (others => '1');

          -- Box 6 (Row 2, Col 3): Red placeholder
          elsif unsigned(pixel_yd) >= 270 and unsigned(pixel_yd) < 470 and
                unsigned(pixel_xd) >= 430 and unsigned(pixel_xd) < 630 then
                box_y <= unsigned(pixel_yd) - 270;
                box_x <= unsigned(pixel_xd) - 430;
              VGA_R <= (others => '1');
              VGA_G <= (others => '0');
              VGA_B <= (others => '0');

          -- Background / Margins outside the 6 boxes: White
          else
            VGA_R <= (others => '1');
            VGA_G <= (others => '1');
            VGA_B <= (others => '1');
          end if;
              
      else -- ven = '0' (blanking interval)
      
         VGA_R <= (others => '0');
         VGA_G <= (others => '0');
         VGA_B <= (others => '0');
         
      end if;

    end process;
    

   
end Behavioral;
