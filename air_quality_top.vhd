-- Arty A7-35T, VHDL-2008. Single master, open drain, external pull-ups.
-- Q=250 at 100 MHz: 4 phases of 2.5 us per I2C bit.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity air_quality_top is
 generic (MS: positive := 100000;
          OLED_ENABLE: boolean := true; OLED_ADDR: natural range 0 to 127 := 60);
 port(clk, reset_n: in std_logic; scl,sda: inout std_logic;
      led: out std_logic_vector(3 downto 0));
end entity;

architecture rtl of air_quality_top is
 subtype octet is std_logic_vector(7 downto 0);
 type bytes is array(natural range <>) of octet;
 function b(n:natural) return octet is
 begin return std_logic_vector(to_unsigned(n,8)); end;
 function crc(d:bytes) return octet is
   variable c:unsigned(7 downto 0):=x"FF";
 begin
   for i in 0 to 5 loop
     c:=c xor unsigned(d(i));
     for j in 1 to 8 loop
       if c(7)='1' then c:=shift_left(c,1) xor x"31";
       else c:=shift_left(c,1); end if;
     end loop;
   end loop;
   return std_logic_vector(c);
 end;
 -- Font 5x7, 8 columns per character.
 function glyph(c:character) return std_logic_vector is
 begin
 case c is
 when '0' => return x"3e5149453e";
 when '1' => return x"00427f4000";
 when '2' => return x"4261514946";
 when '3' => return x"2141454b31";
 when '4' => return x"1814127f10";
 when '5' => return x"2745454539";
 when '6' => return x"3c4a494930";
 when '7' => return x"0171090503";
 when '8' => return x"3649494936";
 when '9' => return x"064949291e";
 when '.' => return x"0060600000";
 when 'A' => return x"7e1111117e";
 when 'C' => return x"3e41414122";
 when 'E' => return x"7f49494941";
 when 'H' => return x"7f0808087f";
 when 'I' => return x"00417f4100";
 when 'M' => return x"7f020c027f";
 when 'N' => return x"7f0408107f";
 when 'O' => return x"3e4141413e";
 when 'P' => return x"7f09090906";
 when 'Q' => return x"3e4151215e";
 when 'R' => return x"7f09192946";
 when 'S' => return x"4649494931";
 when 'T' => return x"01017f0101";
 when 'U' => return x"3f4040403f";
 when 'V' => return x"1f2040201f";
 when 'W' => return x"7f2018207f";
 when 'X' => return x"6314081463";
 when '%' => return x"2313086462";
 when '-' => return x"0808080808";
 when 'B' => return x"7F49494936";
 when ':' => return x"0036360000";
 when others => return x"0000000000";
 end case;
 end;
 -- Double Dabble: mot bit moi chu ky, 16 chu ky cho mot hang so.
 subtype bcd5 is unsigned(19 downto 0);
 signal bcd : bcd5 := (others=>'0');
 signal bin : unsigned(15 downto 0) := (others=>'0');
 signal step_count : natural range 0 to 15 := 0;
 signal char_reg : character := ' ';
 function decimal_char(v:unsigned) return character is
 begin
   return character'val(48 + to_integer(v));
 end;
 function shift_digit(d:bcd5; incoming:std_logic) return bcd5 is
   variable adjusted:bcd5 := d;
 begin
   for k in 0 to 4 loop
     if d(k*4+3 downto k*4)>=5 then
       adjusted(k*4+3 downto k*4):=d(k*4+3 downto k*4)+3;
     end if;
   end loop;
   return adjusted(18 downto 0)&incoming;
 end;
 signal rstpipe:std_logic_vector(1 downto 0):="11";

 signal pull_c,pull_d : std_logic;

 signal rst,req,done,failed,busy,ack_err,time_err,len_err,go:std_logic:='0';
 signal target:natural range 0 to 127:=0;
 signal tx:bytes(0 to 8):=(others=>x"00");
 signal rx:bytes(0 to 6);
 signal tx_flat:std_logic_vector(71 downto 0);
 signal rx_flat:std_logic_vector(55 downto 0);
 signal nw:natural range 0 to 9:=0;
 signal nr:natural range 0 to 7:=0;
 attribute ASYNC_REG : string;
 attribute ASYNC_REG of rstpipe : signal is "TRUE";
 type task_t is (boot,probe,standby,standard,display_init,trigger,fetch,
                 status_read,gas_read,screen,load_num,convert_num,page_set,pick_char,draw,pause_cycle,retry);
 signal task:task_t:=boot;
 signal delay:natural range 0 to 1000*MS:=0;
 signal ens:natural range 82 to 83:=83;
 signal screen_ok,climate_ok,gas_ok: boolean:=false;
 signal temp:integer range -500 to 1500:=0;
 signal hum:natural range 0 to 1000:=0;
 signal ppm,voc:natural range 0 to 65535:=0;
 signal aqi:natural range 0 to 7:=0;
 signal row:natural range 0 to 7:=0;
 signal col:natural range 0 to 15:=0;
 signal blockno:natural range 0 to 3:=0;
 type commands is array(0 to 3) of bytes(0 to 8);
 constant init:commands:=(
 (x"00",x"AE",x"D5",x"80",x"A8",x"3F",x"D3",x"00",x"40"),
 (x"00",x"8D",x"14",x"20",x"02",x"A1",x"C8",x"DA",x"12"),
 (x"00",x"81",x"7F",x"D9",x"F1",x"DB",x"40",x"A4",x"A6"),
 (x"00",x"2E",x"AF",others=>x"00"));
begin

 -- req holds the transaction until done. go pulses at the idle boundary.
 go <= req and not busy and not done;
 failed <= ack_err or time_err or len_err;
 pack_tx: for i in 0 to 8 generate
   tx_flat(8*i+7 downto 8*i)<=tx(i);
 end generate;
 unpack_rx: for i in 0 to 6 generate
   rx(i)<=rx_flat(8*i+7 downto 8*i);
 end generate;
 scl <= '0' when pull_c='1' else 'Z';
 sda <= '0' when pull_d='1' else 'Z';
 master: entity work.i2c_master port map(
   clk=>clk, reset_n=>reset_n, start=>go,
   addr=>std_logic_vector(to_unsigned(target,7)),
   wr_len=>std_logic_vector(to_unsigned(nw,4)),
   rd_len=>std_logic_vector(to_unsigned(nr,3)),
   data_in=>tx_flat, data_out=>rx_flat, busy=>busy, done=>done,
   ack_error=>ack_err, timeout_error=>time_err, length_error=>len_err,
   scl_i=>scl, sda_i=>sda, scl_pull=>pull_c, sda_pull=>pull_d);
 rst<=rstpipe(1);
 process(clk,reset_n) begin
   if reset_n='0' then rstpipe<="11";
   elsif rising_edge(clk) then rstpipe<=rstpipe(0)&'0'; end if;
 end process;
 -- Application FSM. Only one transaction owns SDA/SCL at a time.
 process(clk)
   variable num:string(1 to 5);
   variable line:string(1 to 16);
   variable pixels:std_logic_vector(39 downto 0);
   variable v:integer range 0 to 1500;
   variable raw:natural range 0 to 1048575;
   procedure launch(a,w,r:natural) is
   begin target<=a;nw<=w;nr<=r;req<='1';end;
 begin
 if rising_edge(clk) then
   if rst='1' then
     task<=boot;delay<=0;req<='0';led<="0000";ens<=83;
     gas_ok<=false;climate_ok<=false;screen_ok<=false;
   elsif delay>0 then delay<=delay-1;
   elsif req='0' and done='0' then
     case task is
     when boot => delay<=100*MS;task<=probe;
     when probe => tx(0)<=x"00";launch(ens,1,2);
     when standby => tx(0)<=x"10";tx(1)<=x"01";launch(ens,2,0);
     when standard => tx(0)<=x"10";tx(1)<=x"02";launch(ens,2,0);
     when display_init =>
       tx<=init(blockno);
       if blockno=3 then launch(OLED_ADDR,3,0);else launch(OLED_ADDR,9,0);end if;
     when trigger =>
       tx(0)<=x"AC";tx(1)<=x"33";tx(2)<=x"00";launch(56,3,0);
     when fetch => launch(56,0,7);
     when status_read => tx(0)<=x"20";launch(ens,1,1);
     when gas_read => tx(0)<=x"21";launch(ens,1,5);
     when screen =>
       row<=0;col<=0;
       if screen_ok then task<=load_num;else task<=pause_cycle;end if;
     when load_num =>
       bcd<=(others=>'0'); step_count<=0;
       case row is
         when 1 =>
           if temp<0 then bin<=to_unsigned(-temp,16);
           else bin<=to_unsigned(temp,16); end if;
         when 2 => bin<=to_unsigned(hum,16);
         when 3 => bin<=to_unsigned(ppm,16);
         when 4 => bin<=to_unsigned(voc,16);
         when 5 => bin<=to_unsigned(aqi,16);
         when others => bin<=(others=>'0');
       end case;
       task<=convert_num;
     when convert_num =>
       bcd<=shift_digit(bcd,bin(15));
       bin<=bin(14 downto 0)&'0';
       if step_count=15 then task<=page_set;
       else step_count<=step_count+1; end if;
     when page_set =>
       tx(0)<=x"00";tx(1)<=b(176+row);tx(2)<=x"00";tx(3)<=x"10";
       launch(OLED_ADDR,4,0);
     when pick_char =>
       for i in 0 to 4 loop
         num(5-i):=decimal_char(bcd(i*4+3 downto i*4));
       end loop;
       line:=(others=>' ');
       case row is
       when 0 => line(1 to 11):="AIR MONITOR";
       when 1 =>
         line(1 to 7):="T: ----";
         if climate_ok then

           if temp<0 then line(3):='-';end if;
           line(4 to 10):=num(2 to 4)&"."&num(5)&" C";
         end if;
       when 2 =>
         line(1 to 8):="RH: ----";
         if climate_ok then line(5 to 11):=num(2 to 4)&"."&num(5)&" %";end if;
       when 3 => if gas_ok then line(1 to 14):="ECO2 "&num&" PPM";end if;
       when 4 => if gas_ok then line(1 to 14):="TVOC "&num&" PPB";end if;
       when 5 =>
         if gas_ok then line(1 to 5):="AQI "&num(5);
         else line(1 to 4):="WAIT";end if;
       when 6 => if not climate_ok then line(1 to 9):="AHT ERROR";end if;
       when others => null;
       end case;
       char_reg<=line(col+1);
       task<=draw;
     when draw =>
       pixels:=glyph(char_reg);
       tx(0)<=x"40";
       for i in 0 to 4 loop tx(i+1)<=pixels(39-8*i downto 32-8*i);end loop;
       tx(6)<=x"00";tx(7)<=x"00";tx(8)<=x"00";launch(OLED_ADDR,9,0);
     when pause_cycle => delay<=1000*MS;task<=trigger;
     when retry =>
       led<="1010";gas_ok<=false;screen_ok<=false;delay<=1000*MS;task<=probe;
     end case;
   elsif req='1' and done='1' then
     req<='0';
     case task is
     when probe =>
       if failed='0' and rx(0)=x"60" and rx(1)=x"01" then
         task<=standby;led<="0000";
       elsif ens=83 then ens<=82;task<=probe;
       else ens<=83;task<=retry;end if;
     when standby =>
       if failed='1' then task<=retry;else task<=standard;delay<=20*MS;end if;
     when standard =>
       if failed='1' then task<=retry;
       else
         blockno<=0;delay<=50*MS;
         if OLED_ENABLE then task<=display_init;else task<=trigger;end if;
       end if;
     when display_init =>
       if failed='1' then screen_ok<=false;task<=trigger;
       elsif blockno=3 then screen_ok<=true;task<=trigger;
       else blockno<=blockno+1;end if;
     when trigger =>
       climate_ok<=false;
       if failed='1' then task<=status_read;else delay<=100*MS;task<=fetch;end if;
     when fetch =>
       if failed='0' and rx(0)(7)='0' and rx(0)(3)='1' and crc(rx)=rx(6) then
         raw:=to_integer(unsigned(rx(1))) * 4096 + to_integer(unsigned(rx(2))) * 16
             + to_integer(unsigned(rx(3)(7 downto 4)));
         hum<=(raw*1000+524288)/1048576;
         raw:=to_integer(unsigned(rx(3)(3 downto 0)))*65536+
              to_integer(unsigned(rx(4)))*256+to_integer(unsigned(rx(5)));
         temp<=(raw*2000+524288)/1048576-500;
         climate_ok<=true;
       end if;
       task<=status_read;
         when status_read =>
       if failed='1' or rx(0)(6)='1' then
         task <= retry;
       elsif rx(0)(3 downto 2) = "11" then
         gas_ok <= false;
         led <= '0' & rx(0)(7) & rx(0)(3 downto 2);
         task <= screen;
       elsif rx(0)(1) = '1' then
         task <= gas_read;
       else
         task <= screen;
       end if;
     when gas_read =>
       v:=to_integer(unsigned(rx(0)(2 downto 0)));
       if failed='1' or v<1 or v>5 then task<=retry;
       else
         aqi<=v;gas_ok<=true;
         voc<=to_integer(unsigned(rx(2)))*256+to_integer(unsigned(rx(1)));
         ppm<=to_integer(unsigned(rx(4)))*256+to_integer(unsigned(rx(3)));
         case v is
         when 1=>led<="0000";when 2=>led<="0001";when 3=>led<="0011";
         when 4=>led<="0111";when others=>led<="1111";
         end case;
         task<=screen;
       end if;
     when page_set | draw =>
       if failed='1' then screen_ok<=false;task<=pause_cycle;
       elsif task=page_set then task<=pick_char;
       elsif col<15 then col<=col+1;task<=pick_char;
       elsif row<7 then col<=0;row<=row+1;task<=load_num;
       else task<=pause_cycle;end if;
     when others=>task<=retry;
     end case;
   end if;
 end if;
 end process;
end architecture;
