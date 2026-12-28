-- I2C Standard-mode, single master. VHDL-2008.
-- 100 MHz clock. Change QUARTER_CYCLES for other clock frequencies.
-- Byte 0 occupies bits 7:0. On the wire, MSB first.
-- Pulse start for one clock while idle. Sample outputs at done.
-- The caller must wait for done before launching the next transfer.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity i2c_master is
  generic (
    QUARTER_CYCLES : positive := 250;
    TIMEOUT_CYCLES : positive := 4000000
  );
  port (
    clk, reset_n : in std_logic;
    start        : in std_logic;
    addr         : in std_logic_vector(6 downto 0);
    wr_len       : in std_logic_vector(3 downto 0); -- 0..9
    rd_len       : in std_logic_vector(2 downto 0); -- 0..7
    data_in      : in std_logic_vector(71 downto 0);
    data_out     : out std_logic_vector(55 downto 0);
    busy, done   : out std_logic;
    ack_error, timeout_error, length_error : out std_logic;
    scl_i,sda_i : in std_logic; scl_pull,sda_pull : out std_logic
  );
end entity;

architecture rtl of i2c_master is
  type state_t is (idle, bus_free, start_sda, start_hold, pull_scl,
                   setup_bit, release_scl, sample_bit, end_bit,
                   restart_setup, restart_high, stop_setup, stop_high,
                   stop_hold, stop_release);
  signal state : state_t := idle;
  signal div : natural range 0 to QUARTER_CYCLES-1 := 0;
  signal timer : natural range 0 to TIMEOUT_CYCLES-1 := 0;
  signal scl_low, sda_low : std_logic := '0';
  signal cm, dm, ci, di : std_logic := '0';
  signal pipe : std_logic_vector(1 downto 0) := "11";
  attribute ASYNC_REG : string;
  attribute ASYNC_REG of cm, dm, ci, di, pipe : signal is "TRUE";
  signal saved_addr : std_logic_vector(6 downto 0);
  signal tx : std_logic_vector(71 downto 0);
  signal rx : std_logic_vector(55 downto 0);
  signal sh : std_logic_vector(7 downto 0);
  signal nwrite, wi : natural range 0 to 9;
  signal nread : natural range 0 to 7;
  signal ri : natural range 0 to 6;
  signal bitno : natural range 0 to 8;
  signal reading, address_byte, nack, armed : std_logic := '0';
begin
  -- Open drain: chi keo xuong 0 hoac nha duong day.
  scl_pull <= scl_low;
  sda_pull <= sda_low;
  data_out <= rx;
  busy <= '1' when state/=idle or pipe(1)='1' else '0';

  process(clk, reset_n) begin
    if reset_n='0' then pipe<="11";
    elsif rising_edge(clk) then pipe<=pipe(0)&'0'; end if;
  end process;

  process(clk) begin
    if rising_edge(clk) then
      cm<=to_x01(scl_i); ci<=cm;
      dm<=to_x01(sda_i); di<=dm;
    end if;
  end process;

  process(clk)
    variable w,r : natural;
  begin
    if rising_edge(clk) then
      done<='0';
      if start='0' then armed<='1'; end if;
      if pipe(1)='1' then
        state<=idle; scl_low<='0'; sda_low<='0'; armed<='1';
        ack_error<='0'; timeout_error<='0'; length_error<='0';
        div<=0; timer<=0; rx<=(others=>'0');
      elsif state=idle then
        div<=0; timer<=0;
        if start='1' and armed='1' then
          armed<='0'; ack_error<='0'; timeout_error<='0'; length_error<='0';
          w:=to_integer(unsigned(wr_len)); r:=to_integer(unsigned(rd_len));
          rx<=(others=>'0');
          if w>9 or (w=0 and r=0) then
            length_error<='1'; done<='1';
          else
            saved_addr<=addr; tx<=data_in; nwrite<=w; nread<=r;
            wi<=0; ri<=0; address_byte<='1'; state<=bus_free;
            if w=0 then reading<='1'; sh<=addr&'1';
            else reading<='0'; sh<=addr&'0'; end if;
          end if;
        end if;
      elsif timer=TIMEOUT_CYCLES-1 then
        -- Timeout toan giao dich: nha ca hai day, khong ep bus len 1.
        timeout_error<='1'; done<='1'; state<=idle;
        scl_low<='0'; sda_low<='0';
      else
        timer<=timer+1;
        -- Cho SCL thuc su len cao khi thiet bi keo dai xung clock.
        if (state=sample_bit or state=stop_hold or state=bus_free) and
           (ci/='1' or (state=bus_free and di/='1')) then
          div<=0;
        elsif div<QUARTER_CYCLES-1 then div<=div+1;
        else
          div<=0;
          case state is
            when bus_free => state<=start_sda;
            when start_sda => sda_low<='1'; state<=start_hold;
            when start_hold => state<=pull_scl;
            when pull_scl => scl_low<='1'; bitno<=0; state<=setup_bit;
            -- Pha 1: dat bit tren SDA trong luc SCL thap.
            when setup_bit =>
              if reading='1' and address_byte='0' then
                if bitno=8 and ri+1<nread then sda_low<='1';
                else sda_low<='0'; end if;
              elsif bitno=8 then sda_low<='0';
              else sda_low<=not sh(7); end if;
              state<=release_scl;
            -- Pha 2: nha SCL.
            when release_scl => scl_low<='0'; state<=sample_bit;
            -- Pha 3: lay mau, xung thu 9 danh cho ACK/NACK.
            when sample_bit =>
              if bitno<8 then sh<=sh(6 downto 0)&di;
              else nack<=di; end if;
              state<=end_bit;
            -- Pha 4: ha SCL, quyet dinh byte tiep theo.
            when end_bit =>
              scl_low<='1';
              if bitno<8 then bitno<=bitno+1; state<=setup_bit;
              else
                bitno<=0; address_byte<='0';
                if reading='1' and address_byte='0' then
                  rx(8*ri+7 downto 8*ri)<=sh;
                  if ri+1=nread then state<=stop_setup;
                  else ri<=ri+1; state<=setup_bit; end if;
                elsif nack/='0' then ack_error<='1'; state<=stop_setup;
                elsif reading='1' then state<=setup_bit;
                elsif wi<nwrite then
                  sh<=tx(7 downto 0); tx<=x"00"&tx(71 downto 8);
                  wi<=wi+1; state<=setup_bit;
                elsif nread>0 then
                  reading<='1'; address_byte<='1'; sh<=saved_addr&'1';
                  state<=restart_setup;
                else state<=stop_setup; end if;
              end if;
            when restart_setup => sda_low<='0'; state<=restart_high;
            when restart_high => scl_low<='0'; state<=bus_free;
            when stop_setup => sda_low<='1'; state<=stop_high;
            when stop_high => scl_low<='0'; state<=stop_hold;
            when stop_hold => state<=stop_release;
            when stop_release =>
              sda_low<='0'; done<='1'; state<=idle;
            when others => state<=idle;
          end case;
        end if;
      end if;
    end if;
  end process;
end architecture;
