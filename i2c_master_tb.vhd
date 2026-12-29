-- VHDL-2008 testbench for the split I2C ports in AQ_IO/i2c_master.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity i2c_master_tb is end;
architecture sim of i2c_master_tb is
  signal clk,reset_n,start : std_logic:='0';
  signal busy,done,ack_error,timeout_error,length_error : std_logic;
  signal scl,sda : std_logic:='H';
  signal scl_pull, sda_pull : std_logic;
  signal d,stretch : std_logic:='Z';
  signal addr : std_logic_vector(6 downto 0);
  signal wr_len : std_logic_vector(3 downto 0);
  signal rd_len : std_logic_vector(2 downto 0);
  signal data_in : std_logic_vector(71 downto 0);
  signal data_out : std_logic_vector(55 downto 0);
  signal test_id : natural:=0;
  subtype octet is std_logic_vector(7 downto 0);
begin
  clk<=not clk after 5 ns;
  scl<='H'; sda<='H'; -- dien tro keo len mo phong
  -- Resolve master and slave open-drain drivers on the shared bus.
  scl <= '0' when scl_pull = '1' else 'Z';
  sda <= '0' when sda_pull = '1' else 'Z';
  scl<=stretch; sda<=d;
  dut: entity work.i2c_master
    generic map(QUARTER_CYCLES=>250,TIMEOUT_CYCLES=>150000)
    port map (
      clk           => clk,
      reset_n       => reset_n,
      start         => start,
      addr          => addr,
      wr_len        => wr_len,
      rd_len        => rd_len,
      data_in       => data_in,
      data_out      => data_out,
      busy          => busy,
      done          => done,
      ack_error     => ack_error,
      timeout_error => timeout_error,
      length_error  => length_error,
      scl_i         => scl,
      sda_i         => sda,
      scl_pull      => scl_pull,
      sda_pull      => sda_pull
    );

  process begin wait for 8 ms; assert false report "Simulation hung" severity failure;wait;end process;
  process(scl)
    variable t:time:=0 ns;
  begin
    if now>0 ns and test_id>0 and test_id<7 then
      if rising_edge(scl) then assert now-t>=4700 ns report "SCL low too short" severity failure;
      elsif falling_edge(scl) then assert now-t>=4 us report "SCL high too short" severity failure;
      end if;
      t:=now;
    end if;
  end process;
  process
    procedure launch(id,a,w,r:natural; payload:std_logic_vector(71 downto 0):=(others=>'0')) is
    begin
      wait until falling_edge(clk);
      test_id<=id;addr<=std_logic_vector(to_unsigned(a,7));
      wr_len<=std_logic_vector(to_unsigned(w,4));rd_len<=std_logic_vector(to_unsigned(r,3));
      data_in<=payload;start<='1';
      wait until falling_edge(clk);start<='0';
      data_in<=(others=>'0'); -- verify input latch
    end;
    procedure check_result(a,t,l:std_logic) is
    begin
      if done/='1' then wait until done='1';end if;
      wait for 1 ns;
      assert busy='0' and ack_error=a and timeout_error=t and length_error=l
        report "Incorrect flags" severity failure;
      wait until falling_edge(clk);
      wait until falling_edge(clk);
      assert done='0' report "done must be a pulse" severity failure;
    end;
   procedure start_bus is begin
     wait until falling_edge(sda) and to_x01(scl)='1';
     wait until falling_edge(scl);
   end;
   procedure stop_bus is begin
     wait until rising_edge(sda) and to_x01(scl)='1';
   end;
   procedure take(expected:integer;ack:boolean:=true) is
     variable x:octet;
   begin
     for i in 7 downto 0 loop
       wait until rising_edge(scl);x(i):=to_x01(sda);wait until falling_edge(scl);
     end loop;
     if expected>=0 then
       assert unsigned(x)=expected report "Expected "&integer'image(expected)&
         " got "&integer'image(to_integer(unsigned(x))) severity failure;
     end if;
     if ack then d<='0';end if;
     wait until rising_edge(scl);wait until falling_edge(scl);d<='Z';
   end;
   procedure give(n:natural;last:boolean:=false) is
     variable x:octet:=std_logic_vector(to_unsigned(n,8));
   begin
     for i in 7 downto 0 loop
       if x(i)='0' then d<='0';else d<='Z';end if;
       wait until rising_edge(scl);wait until falling_edge(scl);
     end loop;
     d<='Z';wait until rising_edge(scl);
     assert (last and to_x01(sda)='1') or (not last and to_x01(sda)='0')
        report "Incorrect ACK/NACK" severity failure;
     wait until falling_edge(scl);
   end;
  begin
    wait for 100 ns;reset_n<='1';wait for 10 us;
    -- 1. ENS160: 0x53 W, register 00, repeated START, 0x53 R.
    launch(1,83,1,2);start_bus;take(166);take(0);
    start_bus;take(167);give(96);give(1,true);stop_bus;
    check_result('0','0','0');
    assert data_out(15 downto 0)=x"0160" severity failure;
    report "PASS 1 ENS160 ID=0160";
    -- 2. AHT21: trigger command AC 33 00 with clock stretching.
    launch(2,56,3,0,x"0000000000000033AC");start_bus;
    stretch<='0';wait for 16 us;stretch<='Z';
    take(112);take(172);take(51);take(0);stop_bus;check_result('0','0','0');
    report "PASS 2 AHT21 write and stretching";
    -- 3. Pure read. Device model sends a known frame.
    launch(3,56,0,7);start_bus;take(113);
    give(8);give(128);give(0);give(6);give(0);give(0);give(166,true);
    stop_bus;check_result('0','0','0');
    assert data_out=x"A6000006008008" severity failure;
    report "PASS 3 read 7 bytes, last NACK";
    launch(4,60,9,0,x"080706050403020140");start_bus;take(120);take(64);
    for i in 1 to 8 loop take(i);end loop;
    stop_bus;check_result('0','0','0');report "PASS 4 OLED 9-byte write";
    launch(5,82,1,0);start_bus;take(164,false);stop_bus;
    check_result('1','0','0');report "PASS 5 address NACK";
    launch(6,83,2,0);start_bus;take(166);take(0,false);stop_bus;
    check_result('1','0','0');report "PASS 6 data NACK";
    launch(7,83,0,0);check_result('0','0','1');
    launch(7,83,10,0);check_result('0','0','1');report "PASS 7 invalid lengths";
    stretch<='0';launch(8,83,1,0);check_result('0','1','0');stretch<='Z';
    report "PASS 8 bus timeout";
    launch(9,83,1,0);start_bus;take(166);take(0);stop_bus;
    check_result('0','0','0');report "PASS 9 recovery";
    report "ALL TESTS PASSED";std.env.finish;wait;
  end process;
end;
