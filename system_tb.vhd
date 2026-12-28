
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity system_tb is end;
architecture sim of system_tb is
 signal clk,rst_n:std_logic:='0';
 signal scl,sda:std_logic:='H';
 signal d:std_logic:='Z';
 signal led:std_logic_vector(3 downto 0);
 subtype octet is std_logic_vector(7 downto 0);
begin
 clk<=not clk after 5 ns;
 rst_n<='1' after 100 ns;
 scl<='H';sda<='H';sda<=d;
 dut:entity work.air_quality_top generic map(MS=>1000)
     port map(clk => clk, reset_n => rst_n, scl => scl, sda => sda, led => led);
 process begin wait for 500 ms;assert false report "TIMEOUT" severity failure;wait;end process;
 process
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
   procedure ens_read(reg:natural) is begin
     start_bus;take(16#A4#);take(reg);start_bus;take(16#A5#);
   end;
   procedure climate(bad:boolean) is begin
     start_bus;take(112);take(172);take(51);take(0);stop_bus;
     start_bus;take(113);give(8);give(128);give(0);give(6);give(0);give(0);
     if bad then give(0,true);else give(166,true);end if;stop_bus;
   end;
   procedure frame(valid:boolean) is
     variable first:integer;
   begin
     for r in 0 to 7 loop
       start_bus;take(120);take(0);take(176+r);take(0);take(16);stop_bus;
       for c in 0 to 15 loop
         start_bus;take(120);take(64);first:=-1;
         if valid then
           if r=1 and c=4 then first:=66;end if; -- '2' in 025.0
           if r=2 and c=5 then first:=39;end if; -- '5' in 050.0
           if r=3 and c=7 then first:=39;end if; -- 00550 ppm
           if r=4 and c=8 then first:=54;end if; -- 00080 ppb
           if r=5 and c=4 then first:=33;end if; -- AQI 3
         else
           if r=5 and c=0 then first:=127;end if; -- WAIT
           if r=6 and c=0 then first:=126;end if; -- AHT ERROR
         end if;
         take(first);
         for i in 1 to 7 loop take(-1);end loop;stop_bus;
       end loop;
     end loop;
   end;
 begin
   start_bus;take(166,false);stop_bus;
   ens_read(0);give(96);give(1,true);stop_bus;
   report "PASS address fallback, repeated START and ENS160 ID";
   for i in 1 to 2 loop
     start_bus;take(164);take(16);take(i);stop_bus;
   end loop;
   for k in 0 to 3 loop
     start_bus;take(120);take(0);
     if k=3 then take(46);take(175);
     else for j in 1 to 8 loop take(-1);end loop;end if;stop_bus;
   end loop;
     climate(true);ens_read(32);give(14,true);stop_bus;
   frame(false);assert led="0011" severity failure;
   report "PASS CRC rejection and warm-up";
   climate(false);ens_read(32);give(2,true);stop_bus;
   ens_read(33);give(3);give(80);give(0);give(38);give(2,true);stop_bus;
   frame(true);assert led="0011" severity failure;
   report "PASS 25 C, 50 pct, 550 ppm, 80 ppb, AQI 3, LED and OLED";
   std.env.finish;wait;
 end process;
end;
