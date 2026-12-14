function MaelaneTG()
% MaelaneTG  -  DTMF STUDIO, one self-contained file.
% SPR307B Signal Processing project  |  Maelane TG  |  221847989
%
% HOW TO RUN: put this single file in any folder, make that folder the MATLAB
% current folder, and type   MaelaneTG   in the Command Window.
% Needs MATLAB R2020a or newer (uifigure-based interface).
%
% Signal chain (shown by the lamps in the header):
%   KEYPAD -> ENCODER -> CHANNEL (AWGN) -> FILTERS -> GOERTZEL -> DISPLAY
%
% FILE LAYOUT
%   1. The GUI (this function and its nested callbacks)
%   2. DSP library at the bottom of the file, written from the equations:
%        dtmf_config, dtmf_encode_digit, dtmf_encode_sequence, my_fft,
%        my_bandpass, my_filter, my_freqresp, my_goertzel, dtmf_segment,
%        dtmf_decode_digit, dtmf_decode_sequence, my_randn, my_awgn,
%        text_to_dtmf, dtmf_to_text
%   No Signal Processing Toolbox functions (fft, goertzel, awgn, filter) are used.

cfg = dtmf_config();
fs  = cfg.fs;

% ---- shown in the header (edit these if you ever need to change them) ----
studentName = 'Maelane TG';
studentNo   = '221847989';

%% ===================== COLOURS =====================
U = struct('bg',[0.067 0.082 0.110], 'panel',[0.105 0.127 0.165], ...
           'panel2',[0.165 0.195 0.245], 'fg',[0.90 0.93 0.96], ...
           'muted',[0.55 0.62 0.69], 'cyan',[0.25 0.85 0.95], ...
           'amber',[1.00 0.72 0.22], 'green',[0.30 0.85 0.50], ...
           'red',[0.95 0.38 0.38], 'lcdbg',[0.04 0.16 0.11], ...
           'lcdfg',[0.45 1.00 0.65], 'ink',[0.03 0.10 0.12]);
AXC.dark  = struct('bg',[0.035 0.055 0.075], 'fg',[0.82 0.88 0.92], ...
                   'grid',[0.32 0.40 0.46], 'l1',[0.25 0.85 0.95], ...
                   'l2',[1.00 0.72 0.22], 'good',[0.30 0.90 0.50], ...
                   'bad',[1.00 0.40 0.40], 'outer',U.panel);
AXC.paper = struct('bg',[1 1 1], 'fg',[0.10 0.12 0.16], ...
                   'grid',[0.75 0.78 0.82], 'l1',[0.10 0.30 0.70], ...
                   'l2',[0.88 0.42 0.05], 'good',[0.10 0.55 0.25], ...
                   'bad',[0.80 0.15 0.15], 'outer',[1 1 1]);
themeName = 'dark';
T = AXC.dark;

%% ===================== FILTERS (same design as dtmf_decode_digit) =====================
[bL, aL] = my_bandpass(sqrt(697*941),   1.5, fs);
[bH, aH] = my_bandpass(sqrt(1209*1633), 2.0, fs);

%% ===================== STATE =====================
x_tx = [];  x_rx = [];  sentMsg = '';
hasDec = false;  dec = '';
segStarts = [];  segStops = [];  frameE = [];  frameThr = 0;
ampMat = [];  margVec = [];  tableData = cell(0,9);
sweep = [];  ap = [];  logs = cell(0,1);
axAll = {};  axName = {};  axBase = {};
tblHeader = {'#','Sent','Decoded','Low Hz','High Hz','Low amp','High amp','Margin dB','Status'};

%% ===================== WINDOW =====================
fig = uifigure('Name',['DTMF Studio  -  ' studentName '  (' studentNo ')'], ...
    'Position',[20 30 1360 780],'Color',U.bg);
fig.CloseRequestFcn = @(~,~) closeApp();
fig.DeleteFcn = @(~,~) killClock();

root = uigridlayout(fig,[3 2]);
root.RowHeight = {72,'1x',26};
root.ColumnWidth = {340,'1x'};
root.Padding = [10 10 10 10];
root.RowSpacing = 8;
root.ColumnSpacing = 10;
root.BackgroundColor = U.bg;

%% ----- menu -----
mFile = uimenu(fig,'Text','File');
uimenu(mFile,'Text','Save TX WAV...','MenuSelectedFcn',@(~,~) saveWav('tx'));
uimenu(mFile,'Text','Save RX WAV...','MenuSelectedFcn',@(~,~) saveWav('rx'));
uimenu(mFile,'Text','Load WAV and decode...','Separator','on','MenuSelectedFcn',@(~,~) loadWav());
uimenu(mFile,'Text','Export all plots (PNG)...','Separator','on','MenuSelectedFcn',@(~,~) exportPlots());
uimenu(mFile,'Text','Export results (CSV)...','MenuSelectedFcn',@(~,~) exportCsv());
uimenu(mFile,'Text','Exit','Separator','on','MenuSelectedFcn',@(~,~) closeApp());
mView = uimenu(fig,'Text','View');
uimenu(mView,'Text','Plot theme: Scope (dark)','MenuSelectedFcn',@(~,~) setTheme('dark'));
uimenu(mView,'Text','Plot theme: Paper (white, for the report)','MenuSelectedFcn',@(~,~) setTheme('paper'));
mHelp = uimenu(fig,'Text','Help');
uimenu(mHelp,'Text','Quick guide','MenuSelectedFcn',@(~,~) showGuide());

%% ----- header with pipeline lamps -----
hp = uipanel(root,'BackgroundColor',U.panel,'BorderType','none');
hp.Layout.Row = 1;  hp.Layout.Column = [1 2];
hg = uigridlayout(hp,[1 8]);
hg.ColumnWidth = {290,'1x','1x','1x','1x','1x','1x',210};
hg.Padding = [14 6 14 6];  hg.ColumnSpacing = 6;  hg.BackgroundColor = U.panel;
tg = uigridlayout(hg,[2 1]);
tg.Layout.Column = 1;  tg.RowHeight = {32,20};
tg.Padding = [0 0 0 0];  tg.RowSpacing = 0;  tg.BackgroundColor = U.panel;
titleLbl = uilabel(tg,'Text','DTMF STUDIO','FontSize',24,'FontWeight','bold','FontColor',U.cyan);
titleLbl.Layout.Row = 1;
whoLbl = uilabel(tg,'Text',[studentName '   |   ' studentNo],'FontSize',13, ...
    'FontWeight','bold','FontColor',U.amber);
whoLbl.Layout.Row = 2;
lampNames = {'KEYPAD','ENCODER','CHANNEL','FILTERS','GOERTZEL','DISPLAY'};
lamp = cell(1,6);
for ii = 1:6
    lamp{ii} = uilabel(hg,'Text',lampNames{ii},'HorizontalAlignment','center', ...
        'FontWeight','bold','FontSize',13,'BackgroundColor',U.panel2,'FontColor',U.muted);
    lamp{ii}.Layout.Column = ii + 1;
end

% live clock and date (right end of the header)
ckg = uigridlayout(hg,[2 1]);
ckg.Layout.Column = 8;  ckg.RowHeight = {30,20};
ckg.Padding = [0 0 0 0];  ckg.RowSpacing = 0;  ckg.BackgroundColor = U.panel;
timeLbl = uilabel(ckg,'Text','--:--:--','FontSize',22,'FontWeight','bold', ...
    'FontColor',U.cyan,'HorizontalAlignment','right');
timeLbl.Layout.Row = 1;
dateLbl = uilabel(ckg,'Text','','FontSize',12,'FontColor',U.muted,'HorizontalAlignment','right');
dateLbl.Layout.Row = 2;
updateClock();
clockTimer = timer('ExecutionMode','fixedRate','Period',1,'BusyMode','drop', ...
    'TimerFcn',@(~,~) updateClock());
start(clockTimer);

%% ----- left control panel -----
lp = uipanel(root,'BackgroundColor',U.panel,'BorderType','none');
lp.Layout.Row = 2;  lp.Layout.Column = 1;
lg = uigridlayout(lp,[14 1]);
lg.RowHeight = {34,34,140,30,30,22,36,28,48,38,32,30,30,28};
lg.Padding = [10 10 10 10];  lg.RowSpacing = 4;
lg.BackgroundColor = U.panel;  lg.Scrollable = 'on';

% row 1: TX LCD (editable)
rowTx = uigridlayout(lg,[1 2]);
rowTx.Layout.Row = 1;  rowTx.ColumnWidth = {34,'1x'};
rowTx.Padding = [0 0 0 0];  rowTx.ColumnSpacing = 4;  rowTx.BackgroundColor = U.panel;
lblTx = uilabel(rowTx,'Text','TX','FontWeight','bold','FontSize',14,'FontColor',U.cyan);
lblTx.Layout.Column = 1;
msgField = uieditfield(rowTx,'text','Value','','FontName','Consolas','FontSize',16, ...
    'FontWeight','bold','BackgroundColor',U.lcdbg,'FontColor',U.lcdfg, ...
    'Tooltip','Message to send. Type keys (0-9 * # A-D) or use the keypad below.');
msgField.Layout.Column = 2;
msgField.ValueChangedFcn = @(~,~) msgEdited();

% row 2: RX LCD
rowRx = uigridlayout(lg,[1 2]);
rowRx.Layout.Row = 2;  rowRx.ColumnWidth = {34,'1x'};
rowRx.Padding = [0 0 0 0];  rowRx.ColumnSpacing = 4;  rowRx.BackgroundColor = U.panel;
lblRx = uilabel(rowRx,'Text','RX','FontWeight','bold','FontSize',14,'FontColor',U.amber);
lblRx.Layout.Column = 1;
rxLcd = uilabel(rowRx,'Text','','FontName','Consolas','FontSize',16,'FontWeight','bold', ...
    'BackgroundColor',U.lcdbg,'FontColor',U.lcdfg,'Tooltip','Decoded digits (like the 16x2 LCD in Proteus)');
rxLcd.Layout.Column = 2;

% row 3: keypad
kg = uigridlayout(lg,[4 4]);
kg.Layout.Row = 3;  kg.Padding = [0 0 0 0];  kg.RowSpacing = 4;  kg.ColumnSpacing = 4;
kg.BackgroundColor = U.panel;
for rr = 1:4
    for cc = 1:4
        kcap = cfg.keys(rr,cc);
        if any(kcap == '0123456789')
            fcol = U.cyan;
        elseif any(kcap == 'ABCD')
            fcol = U.amber;
        else
            fcol = U.green;
        end
        kb = uibutton(kg,'push','Text',kcap,'FontSize',17,'FontWeight','bold', ...
            'BackgroundColor',U.panel2,'FontColor',fcol, ...
            'Tooltip',sprintf('Key %s: %d Hz + %d Hz',kcap,cfg.row_freqs(rr),cfg.col_freqs(cc)));
        kb.Layout.Row = rr;  kb.Layout.Column = cc;
        kb.ButtonPushedFcn = @(~,~) addKey(kcap);
    end
end

% row 4: backspace / clear message / clear plots
eg = uigridlayout(lg,[1 3]);
eg.Layout.Row = 4;  eg.Padding = [0 0 0 0];  eg.ColumnSpacing = 4;  eg.BackgroundColor = U.panel;
b1 = uibutton(eg,'push','Text','Backspace','BackgroundColor',U.panel2,'FontColor',U.fg, ...
    'Tooltip','Delete the last key','ButtonPushedFcn',@(~,~) backspace());
b1.Layout.Column = 1;
b2 = uibutton(eg,'push','Text','Clear msg','BackgroundColor',[0.38 0.17 0.17],'FontColor',U.fg, ...
    'Tooltip','Erase the whole message','ButtonPushedFcn',@(~,~) clearMsg());
b2.Layout.Column = 2;
b3 = uibutton(eg,'push','Text','Clear plots','BackgroundColor',[0.38 0.17 0.17],'FontColor',U.fg, ...
    'Tooltip','Clear all graphs, the table and the RX display','ButtonPushedFcn',@(~,~) clearPlots());
b3.Layout.Column = 3;

% row 5: student ID
ig = uigridlayout(lg,[1 3]);
ig.Layout.Row = 5;  ig.ColumnWidth = {26,'1x',74};
ig.Padding = [0 0 0 0];  ig.ColumnSpacing = 4;  ig.BackgroundColor = U.panel;
lblId = uilabel(ig,'Text','ID','FontWeight','bold','FontColor',U.muted);
lblId.Layout.Column = 1;
idField = uieditfield(ig,'text','Value','','BackgroundColor',U.panel2,'FontColor',U.fg, ...
    'Tooltip','Student number + initials, e.g. 210220001XY');
idField.Layout.Column = 2;
b4 = uibutton(ig,'push','Text','Convert','BackgroundColor',U.panel2,'FontColor',U.amber, ...
    'Tooltip','Turn letters into two-digit codes between * and #','ButtonPushedFcn',@(~,~) convertId());
b4.Layout.Column = 3;

% row 6: noise checkbox + SNR label
cg = uigridlayout(lg,[1 2]);
cg.Layout.Row = 6;  cg.ColumnWidth = {'1x',110};
cg.Padding = [0 0 0 0];  cg.BackgroundColor = U.panel;
noiseChk = uicheckbox(cg,'Text','Add AWGN noise','Value',false,'FontColor',U.fg,'FontWeight','bold');
noiseChk.Layout.Column = 1;
snrLbl = uilabel(cg,'Text','SNR: +20 dB','FontColor',U.amber,'FontWeight','bold','HorizontalAlignment','right');
snrLbl.Layout.Column = 2;

% row 7: SNR slider
snrSlider = uislider(lg,'Limits',[-25 30],'Value',20,'MajorTicks',-20:10:30,'MinorTicks',[], ...
    'FontColor',U.muted);
snrSlider.Layout.Row = 7;
snrSlider.ValueChangedFcn = @(~,~) snrChanged();

% row 8: noise presets
pg = uigridlayout(lg,[1 4]);
pg.Layout.Row = 8;  pg.Padding = [0 0 0 0];  pg.ColumnSpacing = 4;  pg.BackgroundColor = U.panel;
presetTxt = {'CLEAN','10 dB','0 dB','-10 dB'};
presetVal = [NaN 10 0 -10];
for ii = 1:4
    pb = uibutton(pg,'push','Text',presetTxt{ii},'BackgroundColor',U.panel2,'FontColor',U.fg, ...
        'Tooltip','Quick channel preset');
    pb.Layout.Column = ii;
    pb.ButtonPushedFcn = @(~,~) preset(presetVal(ii));
end

% row 9: options
og = uigridlayout(lg,[2 2]);
og.Layout.Row = 9;  og.Padding = [0 0 0 0];  og.RowSpacing = 2;  og.ColumnSpacing = 4;
og.BackgroundColor = U.panel;
filtChk = uicheckbox(og,'Text','Band-pass filters','Value',true,'FontColor',U.fg, ...
    'Tooltip','Filter each frequency group before Goertzel');
filtChk.Layout.Row = 1;  filtChk.Layout.Column = 1;
autoChk = uicheckbox(og,'Text','Auto-decode','Value',true,'FontColor',U.fg, ...
    'Tooltip','Decode straight after TRANSMIT');
autoChk.Layout.Row = 1;  autoChk.Layout.Column = 2;
beepChk = uicheckbox(og,'Text','Key tones','Value',true,'FontColor',U.fg, ...
    'Tooltip','Play the DTMF tone of each keypad key you press');
beepChk.Layout.Row = 2;  beepChk.Layout.Column = 1;
playChk = uicheckbox(og,'Text','Play on send','Value',true,'FontColor',U.fg, ...
    'Tooltip','Play the received audio after TRANSMIT');
playChk.Layout.Row = 2;  playChk.Layout.Column = 2;

% rows 10-11: main actions
txBtn = uibutton(lg,'push','Text','TRANSMIT','FontSize',15,'FontWeight','bold', ...
    'BackgroundColor',U.green,'FontColor',U.ink, ...
    'Tooltip','Encode the message, send it through the channel (and decode if Auto-decode is on)');
txBtn.Layout.Row = 10;
txBtn.ButtonPushedFcn = @(~,~) transmit();
decBtn = uibutton(lg,'push','Text','DECODE RECEIVED SIGNAL','FontWeight','bold', ...
    'BackgroundColor',U.cyan,'FontColor',U.ink, ...
    'Tooltip','Find the tone bursts and decode them');
decBtn.Layout.Row = 11;
decBtn.ButtonPushedFcn = @(~,~) decodeSignal();

% row 12: audio
ag = uigridlayout(lg,[1 3]);
ag.Layout.Row = 12;  ag.Padding = [0 0 0 0];  ag.ColumnSpacing = 4;  ag.BackgroundColor = U.panel;
a1 = uibutton(ag,'push','Text','Play TX','BackgroundColor',U.panel2,'FontColor',U.cyan, ...
    'Tooltip','Play the clean transmitted signal','ButtonPushedFcn',@(~,~) playSig('tx'));
a1.Layout.Column = 1;
a2 = uibutton(ag,'push','Text','Play RX','BackgroundColor',U.panel2,'FontColor',U.amber, ...
    'Tooltip','Play the received (possibly noisy) signal','ButtonPushedFcn',@(~,~) playSig('rx'));
a2.Layout.Column = 2;
a3 = uibutton(ag,'push','Text','Stop','BackgroundColor',U.panel2,'FontColor',U.fg, ...
    'Tooltip','Stop playback','ButtonPushedFcn',@(~,~) stopAudio());
a3.Layout.Column = 3;

% row 13: files
fg2 = uigridlayout(lg,[1 2]);
fg2.Layout.Row = 13;  fg2.Padding = [0 0 0 0];  fg2.ColumnSpacing = 4;  fg2.BackgroundColor = U.panel;
f1 = uibutton(fg2,'push','Text','Save WAV (TX)','BackgroundColor',U.panel2,'FontColor',U.fg, ...
    'Tooltip','Save the transmitted signal as a WAV file','ButtonPushedFcn',@(~,~) saveWav('tx'));
f1.Layout.Column = 1;
f2 = uibutton(fg2,'push','Text','Load WAV + decode','BackgroundColor',U.panel2,'FontColor',U.fg, ...
    'Tooltip','Read a WAV file and decode it','ButtonPushedFcn',@(~,~) loadWav());
f2.Layout.Column = 2;

% row 14: reset
rstBtn = uibutton(lg,'push','Text','RESET EVERYTHING','BackgroundColor',[0.38 0.17 0.17], ...
    'FontColor',U.fg,'Tooltip','Clear message, plots, results and noise settings');
rstBtn.Layout.Row = 14;
rstBtn.ButtonPushedFcn = @(~,~) resetAll();

%% ----- right side: navigation + pages -----
cgrid = uigridlayout(root,[2 1]);
cgrid.Layout.Row = 2;  cgrid.Layout.Column = 2;
cgrid.RowHeight = {36,'1x'};  cgrid.Padding = [0 0 0 0];  cgrid.RowSpacing = 6;
cgrid.BackgroundColor = U.bg;

navPanel = uipanel(cgrid,'BackgroundColor',U.panel,'BorderType','none');
navPanel.Layout.Row = 1;
ng = uigridlayout(navPanel,[1 10]);
ng.ColumnWidth = {105,105,105,105,105,105,'1x',84,70,80};
ng.Padding = [6 4 6 4];  ng.ColumnSpacing = 6;  ng.BackgroundColor = U.panel;
pageNames = {'Signals','Spectrum','Decoder','Results','Noise Lab','Log'};
navBtn = cell(1,6);
for ii = 1:6
    navBtn{ii} = uibutton(ng,'push','Text',pageNames{ii},'FontWeight','bold','FontSize',13);
    navBtn{ii}.Layout.Column = ii;
    navBtn{ii}.ButtonPushedFcn = @(~,~) showPage(ii);
end
lblInsp = uilabel(ng,'Text','Inspect key #','FontColor',U.muted,'HorizontalAlignment','right');
lblInsp.Layout.Column = 8;
inspSpin = uispinner(ng,'Limits',[1 2],'Value',1,'Step',1,'RoundFractionalValues','on', ...
    'BackgroundColor',U.panel2,'FontColor',U.fg);
inspSpin.Layout.Column = 9;
inspSpin.ValueChangedFcn = @(~,~) plotInspect();
keyLbl = uilabel(ng,'Text','Key -','FontWeight','bold','FontColor',U.amber);
keyLbl.Layout.Column = 10;

hostGrid = uigridlayout(cgrid,[1 1]);
hostGrid.Layout.Row = 2;  hostGrid.Padding = [0 0 0 0];  hostGrid.BackgroundColor = U.bg;
page = cell(1,6);
for ii = 1:6
    page{ii} = uipanel(hostGrid,'BackgroundColor',U.panel,'BorderType','none','Visible','off');
    page{ii}.Layout.Row = 1;  page{ii}.Layout.Column = 1;
end

% page 1: signals
g1 = uigridlayout(page{1},[2 2]);
g1.Padding = [8 8 8 8];  g1.RowSpacing = 8;  g1.ColumnSpacing = 8;  g1.BackgroundColor = U.panel;
axTx   = newAx(g1,1,1,'tx_waveform','TRANSMITTED SIGNAL');
axRx   = newAx(g1,1,2,'rx_waveform','RECEIVED SIGNAL');
axEn   = newAx(g1,2,1,'segmentation_energy','SEGMENTATION ENERGY');
axZoom = newAx(g1,2,2,'tone_zoom','SELECTED TONE');

% page 2: spectrum
g2 = uigridlayout(page{2},[2 1]);
g2.Padding = [8 8 8 8];  g2.RowSpacing = 8;  g2.BackgroundColor = U.panel;
axSpTx = newAx(g2,1,1,'spectrum_tx','SPECTRUM - TRANSMITTED');
axSpRx = newAx(g2,2,1,'spectrum_rx','SPECTRUM - RECEIVED');

% page 3: decoder internals
g3 = uigridlayout(page{3},[2 2]);
g3.Padding = [8 8 8 8];  g3.RowSpacing = 8;  g3.ColumnSpacing = 8;  g3.BackgroundColor = U.panel;
axFR   = newAx(g3,1,1,'filter_response','FILTER RESPONSES');
axFO   = newAx(g3,1,2,'filter_outputs','FILTER OUTPUTS');
axBar  = newAx(g3,2,1,'goertzel_bars','GOERTZEL AMPLITUDES');
axHeat = newAx(g3,2,2,'detection_map','DETECTION MAP');

% page 4: results table
g4 = uigridlayout(page{4},[3 1]);
g4.RowHeight = {28,'1x',34};  g4.Padding = [8 8 8 8];  g4.RowSpacing = 6;  g4.BackgroundColor = U.panel;
sumLbl = uilabel(g4,'Text','No results yet. Transmit a message and decode it.','FontSize',14, ...
    'FontColor',U.fg,'FontWeight','bold');
sumLbl.Layout.Row = 1;
tbl = uitable(g4,'ColumnName',tblHeader,'RowName',{},'Data',cell(0,9),'FontSize',13, ...
    'BackgroundColor',[U.panel2; U.panel],'ForegroundColor',U.fg, ...
    'ColumnWidth',{40,60,75,75,75,85,85,95,'auto'});
tbl.Layout.Row = 2;
csvRow = uigridlayout(g4,[1 2]);
csvRow.Layout.Row = 3;  csvRow.ColumnWidth = {170,'1x'};
csvRow.Padding = [0 0 0 0];  csvRow.BackgroundColor = U.panel;
csvBtn = uibutton(csvRow,'push','Text','Export results (CSV)','BackgroundColor',U.panel2, ...
    'FontColor',U.fg,'ButtonPushedFcn',@(~,~) exportCsv());
csvBtn.Layout.Column = 1;

% page 5: noise lab
g5 = uigridlayout(page{5},[3 1]);
g5.RowHeight = {36,26,'1x'};  g5.Padding = [8 8 8 8];  g5.RowSpacing = 6;  g5.BackgroundColor = U.panel;
nc = uigridlayout(g5,[1 6]);
nc.Layout.Row = 1;  nc.ColumnWidth = {100,70,200,120,80,'1x'};
nc.Padding = [0 0 0 0];  nc.ColumnSpacing = 8;  nc.BackgroundColor = U.panel;
lblTr = uilabel(nc,'Text','Trials per key','FontColor',U.fg);
lblTr.Layout.Column = 1;
trialSpin = uispinner(nc,'Limits',[3 60],'Value',10,'Step',1,'RoundFractionalValues','on', ...
    'BackgroundColor',U.panel2,'FontColor',U.fg);
trialSpin.Layout.Column = 2;
sysChk = uicheckbox(nc,'Text','Include full-system curve','Value',true,'FontColor',U.fg, ...
    'Tooltip','Also measure whole-message success using the current message');
sysChk.Layout.Column = 3;
runBtn = uibutton(nc,'push','Text','RUN SWEEP','FontWeight','bold','BackgroundColor',U.cyan, ...
    'FontColor',U.ink,'Tooltip','Measure accuracy against SNR (takes a while)');
runBtn.Layout.Column = 4;
runBtn.ButtonPushedFcn = @(~,~) runSweep();
clrSweepBtn = uibutton(nc,'push','Text','Clear','BackgroundColor',U.panel2,'FontColor',U.fg);
clrSweepBtn.Layout.Column = 5;
clrSweepBtn.ButtonPushedFcn = @(~,~) clearSweep();
tolLbl = uilabel(g5,'Text','Press RUN SWEEP to measure detection accuracy and noise tolerance.', ...
    'FontColor',U.amber,'FontWeight','bold','FontSize',13);
tolLbl.Layout.Row = 2;
axAcc = newAx(g5,3,1,'accuracy_vs_snr','ACCURACY vs SNR');

% page 6: log
g6 = uigridlayout(page{6},[1 1]);
g6.Padding = [8 8 8 8];  g6.BackgroundColor = U.panel;
logArea = uitextarea(g6,'Editable','off','FontName','Consolas','FontSize',13, ...
    'BackgroundColor',U.lcdbg,'FontColor',U.lcdfg);

%% ----- status bar -----
sb = uilabel(root,'Text','Ready.','FontColor',U.muted,'FontSize',12);
sb.Layout.Row = 3;  sb.Layout.Column = [1 2];

%% ----- first draw -----
showPage(1);
refreshAll();
setLamps(0);
logMsg(sprintf('DTMF Studio ready. Operator: %s (%s).',studentName,studentNo));

%% ====================================================================
%                          NESTED FUNCTIONS
%  ====================================================================

    % ---------- axes helpers ----------
    function a = newAx(pgrid, r, c, nm, ttl)
        a = uiaxes(pgrid);
        a.Layout.Row = r;  a.Layout.Column = c;
        axAll{end+1} = a;  axName{end+1} = nm;  axBase{end+1} = ttl; %#ok<AGROW>
        styleAx(a);
    end

    function styleAx(a)
        a.Color = T.bg;  a.XColor = T.fg;  a.YColor = T.fg;
        a.GridColor = T.grid;  a.GridAlpha = 0.6;
        a.XGrid = 'on';  a.YGrid = 'on';  a.Box = 'on';  a.FontSize = 11;
        try
            a.BackgroundColor = T.outer;
        catch
        end
    end

    function startPlot(a)
        cla(a);
        a.UserData = '';
        try
            legend(a,'off');
        catch
        end
        a.XDir = 'normal';  a.YDir = 'normal';
        a.XTickMode = 'auto';  a.YTickMode = 'auto';
        a.XTickLabelMode = 'auto';  a.YTickLabelMode = 'auto';
        xlim(a,'auto');  ylim(a,'auto');
    end

    function lab(a, ttl, xl, yl)
        title(a,ttl,'Color',T.fg,'FontWeight','bold','FontSize',12);
        xlabel(a,xl,'Color',T.fg);
        ylabel(a,yl,'Color',T.fg);
    end

    function leg(a, labels)
        try
            legend(a,labels,'TextColor',T.fg,'Color',T.bg,'EdgeColor',T.grid,'Location','northeast');
        catch
        end
    end

    function showEmpty(a, ttl)
        startPlot(a);
        text(a,0.5,0.5,'no data yet','Units','normalized','HorizontalAlignment','center', ...
            'Color',0.5*(T.fg+T.bg),'FontSize',13);
        a.UserData = 'empty';
        lab(a,ttl,'','');
    end

    function cm = rampMap()
        tt = linspace(0,1,64).';
        cm = (1-tt)*T.bg + tt*T.l1;
    end

    function refreshAll()
        drawFilterResponse();
        plotSignals();
        plotInspect();
        plotAcc();
    end

    % ---------- plots ----------
    function plotSignals()
        if isempty(x_tx)
            showEmpty(axTx,'TRANSMITTED SIGNAL');
        else
            startPlot(axTx);
            t = (0:numel(x_tx)-1)/fs;
            plot(axTx,t,x_tx,'Color',T.l1,'LineWidth',0.8);
            lab(axTx,'TRANSMITTED SIGNAL','Time (s)','Amplitude');
            xlim(axTx,[0 t(end)]);  ylim(axTx,[-1.1 1.1]);
        end
        if isempty(x_rx)
            showEmpty(axRx,'RECEIVED SIGNAL');
            showEmpty(axEn,'SEGMENTATION ENERGY');
            return;
        end
        startPlot(axRx);
        t = (0:numel(x_rx)-1)/fs;
        mx = max(abs(x_rx));
        if mx == 0, mx = 1; end
        plot(axRx,t,x_rx,'Color',T.l2,'LineWidth',0.8);
        hold(axRx,'on');
        if hasDec
            for i = 1:numel(segStarts)
                t0 = segStarts(i)/fs;  t1 = segStops(i)/fs;
                plot(axRx,[t0 t0],[-1.3 1.3]*mx,'--','Color',T.good);
                plot(axRx,[t1 t1],[-1.3 1.3]*mx,'--','Color',T.bad);
                text(axRx,(t0+t1)/2,1.2*mx,dec(i),'Color',T.fg,'FontWeight','bold', ...
                    'HorizontalAlignment','center','FontSize',12);
            end
        end
        hold(axRx,'off');
        lab(axRx,'RECEIVED SIGNAL (after channel)','Time (s)','Amplitude');
        xlim(axRx,[0 t(end)]);  ylim(axRx,[-1.35 1.35]*mx);

        if ~hasDec
            showEmpty(axEn,'SEGMENTATION ENERGY');
            return;
        end
        startPlot(axEn);
        tf = ((1:numel(frameE))-0.5)*0.010;
        plot(axEn,tf,frameE,'-','Color',T.l1,'LineWidth',1.2);
        hold(axEn,'on');
        plot(axEn,[0 tf(end)],[frameThr frameThr],'--','Color',T.bad,'LineWidth',1.2);
        text(axEn,tf(end),frameThr,'threshold ','Color',T.bad,'VerticalAlignment','bottom', ...
            'HorizontalAlignment','right');
        hold(axEn,'off');
        lab(axEn,'SEGMENTATION: FRAME ENERGY vs THRESHOLD','Time (s)','Energy');
        xlim(axEn,[0 tf(end)]);
    end

    function plotInspect()
        if ~hasDec || isempty(segStarts)
            showEmpty(axZoom,'SELECTED TONE: TX vs RX');
            showEmpty(axSpTx,'SPECTRUM - TRANSMITTED');
            showEmpty(axSpRx,'SPECTRUM - RECEIVED');
            showEmpty(axFO,'FILTER OUTPUTS');
            showEmpty(axBar,'GOERTZEL AMPLITUDES');
            showEmpty(axHeat,'DETECTION MAP');
            keyLbl.Text = 'Key -';
            return;
        end
        n = numel(segStarts);
        i = min(max(round(inspSpin.Value),1),n);
        keyLbl.Text = ['Key ' dec(i)];
        trim = round(0.010*fs);
        idx = segStarts(i)+trim : segStops(i)-trim;
        rx = x_rx(idx);
        haveTx = ~isempty(x_tx) && idx(end) <= numel(x_tx);
        if haveTx
            tx = x_tx(idx);
        end

        % 30 ms zoom: transmitted vs received
        n30 = min(numel(rx),round(0.030*fs));
        ms = 1000*(0:n30-1)/fs;
        startPlot(axZoom);
        plot(axZoom,ms,rx(1:n30),'Color',T.l2,'LineWidth',1.0);
        if haveTx
            hold(axZoom,'on');
            plot(axZoom,ms,tx(1:n30),'Color',T.l1,'LineWidth',1.5);
            hold(axZoom,'off');
            leg(axZoom,{'Received','Transmitted'});
        end
        lab(axZoom,sprintf('SELECTED TONE (#%d): 30 ms ZOOM',i),'Time (ms)','Amplitude');

        % spectra (own FFT)
        Nf = 2048;
        fax = (0:Nf-1)*fs/Nf;
        half = 1:Nf/2;
        nl = min(numel(rx),Nf);
        Xr = abs(my_fft([rx(1:nl) zeros(1,Nf-nl)]))*2/nl;
        kd = dec(i);
        if ~isempty(sentMsg) && i <= numel(sentMsg)
            kd = sentMsg(i);
        end
        [r_,c_] = find(cfg.keys == kd);
        fexp = [cfg.row_freqs(r_) cfg.col_freqs(c_)];

        startPlot(axSpRx);
        plot(axSpRx,fax(half),Xr(half),'Color',T.l2,'LineWidth',1.0);
        hold(axSpRx,'on');
        ytop = max(0.55,1.1*max(Xr(half)));
        for q = 1:2
            plot(axSpRx,[fexp(q) fexp(q)],[0 ytop],'--','Color',T.good);
        end
        msk = fax(half) > 2200 & fax(half) < 3800;
        fl = mean(Xr(half(msk)));
        text(axSpRx,1950,0.9*ytop,sprintf('noise floor ~ %.3f',fl),'Color',T.fg, ...
            'HorizontalAlignment','right');
        hold(axSpRx,'off');
        xlim(axSpRx,[500 2000]);  ylim(axSpRx,[0 ytop]);
        lab(axSpRx,sprintf('SPECTRUM - RECEIVED (key #%d, expected %d + %d Hz)',i,fexp(1),fexp(2)), ...
            'Frequency (Hz)','Magnitude');

        if haveTx
            Xt = abs(my_fft([tx(1:nl) zeros(1,Nf-nl)]))*2/nl;
            startPlot(axSpTx);
            plot(axSpTx,fax(half),Xt(half),'Color',T.l1,'LineWidth',1.0);
            hold(axSpTx,'on');
            for q = 1:2
                plot(axSpTx,[fexp(q) fexp(q)],[0 0.55],'--','Color',T.good);
            end
            hold(axSpTx,'off');
            xlim(axSpTx,[500 2000]);  ylim(axSpTx,[0 0.55]);
            lab(axSpTx,sprintf('SPECTRUM - TRANSMITTED (key #%d)',i),'Frequency (Hz)','Magnitude');
        else
            showEmpty(axSpTx,'SPECTRUM - TRANSMITTED (no reference: loaded from file)');
        end

        % filter outputs
        yL = my_filter(bL,aL,my_filter(bL,aL,rx));
        yH = my_filter(bH,aH,my_filter(bH,aH,rx));
        startPlot(axFO);
        plot(axFO,ms,yL(1:n30),'Color',T.l1,'LineWidth',1.2);
        hold(axFO,'on');
        plot(axFO,ms,yH(1:n30),'Color',T.l2,'LineWidth',1.2);
        hold(axFO,'off');
        leg(axFO,{'Low-group output','High-group output'});
        lab(axFO,sprintf('FILTER OUTPUTS (key #%d)',i),'Time (ms)','Amplitude');

        % Goertzel bars
        vals = ampMat(i,:);
        startPlot(axBar);
        bb = bar(axBar,1:8,vals,0.7,'FaceColor','flat');
        cd = repmat(0.5*(T.fg+T.bg),8,1);
        [~,rw] = max(vals(1:4));
        [~,cw] = max(vals(5:8));
        cd(rw,:) = T.l1;
        cd(4+cw,:) = T.l2;
        bb.CData = cd;
        hold(axBar,'on');
        plot(axBar,[0.4 8.6],[cfg.amp cfg.amp],'--','Color',T.good);
        hold(axBar,'off');
        axBar.XTick = 1:8;
        axBar.XTickLabel = cellstr(string([cfg.row_freqs cfg.col_freqs]));
        ylim(axBar,[0 max(0.55,1.1*max(vals))]);
        lab(axBar,sprintf('GOERTZEL AMPLITUDES - KEY %c  (margin %.1f dB)',dec(i),margVec(i)), ...
            'Frequency (Hz)','Amplitude');

        % detection map: every key x every frequency
        startPlot(axHeat);
        imagesc(axHeat,1:n,1:8,ampMat');
        colormap(axHeat,rampMap());
        axHeat.CLim = [0 0.5];
        axHeat.YDir = 'normal';
        axHeat.YTick = 1:8;
        axHeat.YTickLabel = cellstr(string([cfg.row_freqs cfg.col_freqs]));
        if n <= 30
            axHeat.XTick = 1:n;
            axHeat.XTickLabel = cellstr(dec(:));
        end
        hold(axHeat,'on');
        plot(axHeat,[i-0.5 i+0.5 i+0.5 i-0.5 i-0.5],[0.5 0.5 8.5 8.5 0.5],'-','Color',T.l2,'LineWidth',2);
        hold(axHeat,'off');
        lab(axHeat,'DETECTION MAP (Goertzel amplitude)','Detected key','Frequency (Hz)');
    end

    function drawFilterResponse()
        startPlot(axFR);
        f = 1:4000;
        HL = my_freqresp(bL,aL,f,fs).^2;
        HH = my_freqresp(bH,aH,f,fs).^2;
        plot(axFR,f,20*log10(abs(HL)),'Color',T.l1,'LineWidth',1.6);
        hold(axFR,'on');
        plot(axFR,f,20*log10(abs(HH)),'Color',T.l2,'LineWidth',1.6);
        allf = [cfg.row_freqs cfg.col_freqs];
        for q = 1:8
            plot(axFR,[allf(q) allf(q)],[-50 5],':','Color',T.grid);
        end
        hold(axFR,'off');
        xlim(axFR,[0 4000]);  ylim(axFR,[-50 5]);
        leg(axFR,{'Low-group filter','High-group filter'});
        lab(axFR,'BAND-PASS FILTER RESPONSES (dotted = DTMF frequencies)','Frequency (Hz)','Gain (dB)');
    end

    function plotAcc()
        if isempty(sweep)
            showEmpty(axAcc,'ACCURACY vs SNR');
            return;
        end
        startPlot(axAcc);
        plot(axAcc,sweep.snr,sweep.raw,'-o','Color',T.l1,'LineWidth',1.6,'MarkerFaceColor',T.l1);
        hold(axAcc,'on');
        plot(axAcc,sweep.snr,sweep.fil,'-s','Color',T.l2,'LineWidth',1.6,'MarkerFaceColor',T.l2);
        labels = {'Goertzel only','Band-pass + Goertzel'};
        if ~isempty(sweep.sys)
            plot(axAcc,sweep.snrSys,sweep.sys,'-^','Color',T.good,'LineWidth',1.6,'MarkerFaceColor',T.good);
            labels{end+1} = 'Full system (whole message)';
        end
        plot(axAcc,[-30 25],[95 95],'--','Color',T.bad);
        labels{end+1} = '95% target';
        hold(axAcc,'off');
        axAcc.XDir = 'reverse';
        xlim(axAcc,[-27 22]);  ylim(axAcc,[0 105]);
        leg(axAcc,labels);
        lab(axAcc,'DETECTION ACCURACY vs SNR','SNR (dB)   (noisier to the right)','Accuracy / success (%)');
    end

    % ---------- keypad and message ----------
    function addKey(k)
        if numel(msgField.Value) >= 40
            setStatus('Maximum message length is 40 keys.');
            return;
        end
        msgField.Value = [msgField.Value k];
        setLamps(1);
        if beepChk.Value
            keyTone(k);
        end
    end

    function keyTone(k)
        try
            xk = dtmf_encode_digit(k,cfg);
            sound(xk(1:round(0.12*fs)).',fs);
        catch
        end
    end

    function backspace()
        v = msgField.Value;
        if ~isempty(v)
            msgField.Value = v(1:end-1);
        end
    end

    function clearMsg()
        msgField.Value = '';
        setStatus('Message cleared.');
    end

    function msgEdited()
        v = upper(msgField.Value);
        ok = ismember(v,cfg.keys(:).');
        if ~all(ok)
            setStatus('Only 0-9, *, # and A-D are valid DTMF keys. Other characters were removed.');
        end
        msgField.Value = v(ok);
        setLamps(1);
    end

    function convertId()
        try
            s = text_to_dtmf(idField.Value);
            msgField.Value = s;
            logMsg(sprintf('ID "%s" converted to keys %s',idField.Value,s));
            setStatus(sprintf('ID converted: %s  (letters are sent as two-digit codes between * and #)',s));
        catch err
            uialert(fig,err.message,'Cannot convert');
        end
    end

    % ---------- channel controls ----------
    function snrChanged()
        v = round(snrSlider.Value);
        snrSlider.Value = v;
        snrLbl.Text = sprintf('SNR: %+d dB',v);
        noiseChk.Value = true;
    end

    function preset(v)
        if isnan(v)
            noiseChk.Value = false;
        else
            snrSlider.Value = v;
            snrLbl.Text = sprintf('SNR: %+d dB',v);
            noiseChk.Value = true;
        end
    end

    % ---------- main actions ----------
    function transmit()
        m = msgField.Value;
        if isempty(m)
            uialert(fig,'Type or press some keys first.','Empty message');
            return;
        end
        stopAudio();
        sentMsg = m;
        hasDec = false;  dec = '';
        segStarts = [];  segStops = [];  ampMat = [];  margVec = [];
        resetResults();
        rxLcd.Text = '...';

        setLamps(1);  pause(0.10);
        [xt,~] = dtmf_encode_sequence(m,cfg);
        x_tx = xt(:).';
        setLamps(2);  pause(0.10);
        if noiseChk.Value
            [yr,nz] = my_awgn(x_tx,snrSlider.Value,cfg.amp^2);
            x_rx = yr(:).';
            measured = 10*log10(cfg.amp^2/mean(nz.^2));
            chInfo = sprintf('AWGN %+d dB (measured %+.1f dB)',round(snrSlider.Value),measured);
        else
            x_rx = x_tx;
            chInfo = 'clean channel';
        end
        setLamps(3);  pause(0.10);

        inspSpin.Value = 1;
        plotSignals();
        plotInspect();
        logMsg(sprintf('TX "%s" (%d keys, %.2f s), %s',m,numel(m),numel(x_tx)/fs,chInfo));

        if playChk.Value
            playSig('rx');
        end
        if autoChk.Value
            decodeSignal();
        else
            setStatus(['Transmitted over a ' chInfo '. Press DECODE RECEIVED SIGNAL.']);
        end
    end

    function decodeSignal()
        if isempty(x_rx)
            uialert(fig,'Nothing received yet. Transmit a message or load a WAV file.','No signal');
            return;
        end
        useF = filtChk.Value;
        setLamps(4);  pause(0.08);
        [segStarts,segStops,frameE,frameThr] = dtmf_segment(x_rx,cfg);
        n = numel(segStarts);
        trim = round(0.010*fs);
        dec = repmat(' ',1,n);
        ampMat = zeros(n,8);
        margVec = zeros(n,1);
        for i = 1:n
            seg = x_rx(segStarts(i)+trim : segStops(i)-trim);
            [kd,info] = dtmf_decode_digit(seg,cfg,useF);
            dec(i) = kd;
            ampMat(i,:) = [info.amp_low info.amp_high];
            sl = sort(info.amp_low,'descend');
            sh = sort(info.amp_high,'descend');
            margVec(i) = min(20*log10(sl(1)/max(sl(2),eps)),20*log10(sh(1)/max(sh(2),eps)));
        end
        setLamps(5);  pause(0.08);
        hasDec = true;

        % results table
        N = numel(sentMsg);
        data = cell(n,9);
        badRows = [];
        for i = 1:n
            [r_,c_] = find(cfg.keys == dec(i));
            if i <= N
                snt = sentMsg(i);
            else
                snt = '-';
            end
            if isempty(sentMsg)
                stt = 'n/a';
            elseif i <= N && dec(i) == sentMsg(i)
                stt = 'OK';
            elseif i <= N
                stt = 'ERROR';
                badRows(end+1) = i; %#ok<AGROW>
            else
                stt = 'EXTRA';
                badRows(end+1) = i; %#ok<AGROW>
            end
            data(i,:) = {i,snt,dec(i),cfg.row_freqs(r_),cfg.col_freqs(c_), ...
                round(max(ampMat(i,1:4)),3),round(max(ampMat(i,5:8)),3),round(margVec(i),1),stt};
        end
        tableData = data;
        tbl.Data = data;
        removeStyle(tbl);
        if ~isempty(badRows)
            addStyle(tbl,uistyle('BackgroundColor',[0.45 0.13 0.13]),'row',badRows);
        end

        if isempty(sentMsg)
            sumTxt = sprintf('%d bursts found  |  decoded: %s',n,dec);
            finalCol = U.cyan;
        else
            nOK = sum(strcmp(data(:,9),'OK'));
            allOK = strcmp(dec,sentMsg);
            if allOK
                verdict = 'WHOLE MESSAGE CORRECT';
                finalCol = U.green;
            else
                verdict = 'ERRORS PRESENT';
                finalCol = U.red;
            end
            sumTxt = sprintf('Bursts found: %d of %d sent  |  correct digits: %d of %d  |  %s', ...
                n,N,nOK,N,verdict);
        end
        sumLbl.Text = sumTxt;

        % RX LCD
        if n == 0
            rxLcd.Text = 'NO TONES FOUND';
        elseif n > 24
            rxLcd.Text = ['..' dec(end-21:end)];
        else
            rxLcd.Text = dec;
        end

        inspSpin.Value = 1;
        inspSpin.Limits = [1 max(2,n)];
        plotSignals();
        plotInspect();
        setLamps(6,finalCol);
        if n > 0
            txt = dtmf_to_text(dec);
        else
            txt = '-';
        end
        setStatus(sprintf('Decoded: %s   |   text: %s   |   %s',dec,txt,sumTxt));
        logMsg(sprintf('RX decoded "%s" (%s)',dec,sumTxt));
    end

    function resetResults()
        tableData = cell(0,9);
        tbl.Data = cell(0,9);
        removeStyle(tbl);
        sumLbl.Text = 'No results yet. Transmit a message and decode it.';
    end

    function clearPlots()
        stopAudio();
        x_tx = [];  x_rx = [];  sentMsg = '';
        hasDec = false;  dec = '';
        segStarts = [];  segStops = [];  frameE = [];  ampMat = [];  margVec = [];
        resetResults();
        rxLcd.Text = '';
        keyLbl.Text = 'Key -';
        setLamps(0);
        refreshAll();
        setStatus('Plots, table and RX display cleared. The message was kept.');
        logMsg('Plots cleared.');
    end

    function resetAll()
        msgField.Value = '';
        idField.Value = '';
        noiseChk.Value = false;
        snrSlider.Value = 20;
        snrLbl.Text = 'SNR: +20 dB';
        sweep = [];
        tolLbl.Text = 'Press RUN SWEEP to measure detection accuracy and noise tolerance.';
        clearPlots();
        setStatus('Everything reset.');
    end

    % ---------- audio and files ----------
    function playSig(which)
        if strcmp(which,'tx')
            y = x_tx;
        else
            y = x_rx;
        end
        if isempty(y)
            setStatus('Nothing to play yet. Press TRANSMIT first.');
            return;
        end
        stopAudio();
        y = y(:)/max(1,max(abs(y)));
        ap = audioplayer(y,fs);
        play(ap);
    end

    function stopAudio()
        try
            if ~isempty(ap) && isvalid(ap)
                stop(ap);
            end
        catch
        end
    end

    function saveWav(which)
        if strcmp(which,'tx')
            y = x_tx;  dflt = 'dtmf_tx.wav';
        else
            y = x_rx;  dflt = 'dtmf_rx.wav';
        end
        if isempty(y)
            setStatus('Nothing to save yet. Press TRANSMIT first.');
            return;
        end
        [f,p] = uiputfile('*.wav','Save WAV file',dflt);
        if isequal(f,0), return; end
        audiowrite(fullfile(p,f),y(:)/max(1,max(abs(y))),fs);
        logMsg(['Saved ' fullfile(p,f)]);
        setStatus(['Saved ' f]);
    end

    function loadWav()
        [f,p] = uigetfile('*.wav','Select a DTMF WAV file');
        if isequal(f,0), return; end
        [xw,fsw] = audioread(fullfile(p,f));
        if fsw ~= fs
            uialert(fig,sprintf('This WAV is %d Hz but the decoder is designed for %d Hz.',fsw,fs), ...
                'Sampling-rate mismatch');
            return;
        end
        x_rx = xw(:,1).';
        x_tx = [];  sentMsg = '';
        hasDec = false;  dec = '';
        resetResults();
        logMsg(['Loaded ' f]);
        decodeSignal();
    end

    function exportPlots()
        folder = uigetdir(pwd,'Choose a folder for the PNG files');
        if isequal(folder,0), return; end
        cnt = 0;
        for j = 1:numel(axAll)
            a = axAll{j};
            if strcmp(a.UserData,'empty'), continue; end
            try
                exportgraphics(a,fullfile(folder,[axName{j} '.png']),'Resolution',200, ...
                    'BackgroundColor',T.outer);
                cnt = cnt + 1;
            catch err
                logMsg(['Export failed for ' axName{j} ': ' err.message]);
            end
        end
        setStatus(sprintf('%d plots exported to %s',cnt,folder));
        logMsg(sprintf('%d plots exported to %s',cnt,folder));
    end

    function exportCsv()
        if isempty(tableData)
            setStatus('No results to export yet.');
            return;
        end
        [f,p] = uiputfile('*.csv','Save results','dtmf_results.csv');
        if isequal(f,0), return; end
        writecell([tblHeader; tableData],fullfile(p,f));
        logMsg(['Results exported to ' fullfile(p,f)]);
        setStatus(['Results exported to ' f]);
    end

    % ---------- noise lab ----------
    function runSweep()
        runBtn.Enable = 'off';
        try
            rng(7);
            trials = round(trialSpin.Value);
            useF = filtChk.Value;
            snrD = [20 10 5 0 -5 -10 -12 -14 -16 -18 -20 -22 -25];
            snrS = [20 15 10 8 6 4 2 0 -3 -6];
            keysAll = cfg.keys(:).';
            sysOn = sysChk.Value;
            msgS = msgField.Value;
            if isempty(msgS) || ~all(ismember(msgS,cfg.keys(:).'))
                msgS = '210220001';
            end
            nSteps = numel(snrD) + sysOn*numel(snrS);
            stepN = 0;
            dlg = uiprogressdlg(fig,'Title','Noise Lab','Message','Starting sweep...','Value',0);

            accRaw = zeros(size(snrD));
            accFil = zeros(size(snrD));
            for s = 1:numel(snrD)
                okR = 0;  okF = 0;
                for kc = 1:numel(keysAll)
                    xk = dtmf_encode_digit(keysAll(kc),cfg);
                    for tr = 1:trials
                        y = my_awgn(xk,snrD(s),cfg.amp^2);
                        okR = okR + (dtmf_decode_digit(y,cfg,false) == keysAll(kc));
                        okF = okF + (dtmf_decode_digit(y,cfg,true)  == keysAll(kc));
                    end
                end
                tot = numel(keysAll)*trials;
                accRaw(s) = 100*okR/tot;
                accFil(s) = 100*okF/tot;
                stepN = stepN + 1;
                dlg.Value = stepN/nSteps;
                dlg.Message = sprintf('Digit identification: SNR %d dB done',snrD(s));
            end

            sysAcc = [];
            if sysOn
                [xs,~] = dtmf_encode_sequence(msgS,cfg);
                sysAcc = zeros(size(snrS));
                for s = 1:numel(snrS)
                    ok = 0;
                    for tr = 1:trials
                        y = my_awgn(xs,snrS(s),cfg.amp^2);
                        ok = ok + strcmp(dtmf_decode_sequence(y,cfg,useF),msgS);
                    end
                    sysAcc(s) = 100*ok/trials;
                    stepN = stepN + 1;
                    dlg.Value = stepN/nSteps;
                    dlg.Message = sprintf('Full system: SNR %d dB done',snrS(s));
                end
            end
            close(dlg);

            sweep = struct('snr',snrD,'raw',accRaw,'fil',accFil,'snrSys',snrS,'sys',sysAcc);
            tR = tolOf(snrD,accRaw);
            tF = tolOf(snrD,accFil);
            txt = sprintf('Noise tolerance (accuracy >= 95%%):   Goertzel only %s   |   with filters %s', ...
                tolStr(tR),tolStr(tF));
            if sysOn
                txt = [txt sprintf('   |   full system %s',tolStr(tolOf(snrS,sysAcc)))];
            end
            tolLbl.Text = txt;
            plotAcc();
            logMsg(['Noise sweep done. ' txt]);
            setStatus('Noise sweep finished.');
        catch err
            runBtn.Enable = 'on';
            try
                close(dlg);
            catch
            end
            uialert(fig,err.message,'Sweep failed');
            return;
        end
        runBtn.Enable = 'on';
    end

    function tol = tolOf(snrs, acc)
        j = find(acc < 95,1);
        if isempty(j)
            tol = snrs(end);
        elseif j == 1
            tol = NaN;
        else
            tol = snrs(j-1);
        end
    end

    function s = tolStr(v)
        if isnan(v)
            s = 'n/a';
        else
            s = sprintf('%d dB',v);
        end
    end

    function clearSweep()
        sweep = [];
        tolLbl.Text = 'Press RUN SWEEP to measure detection accuracy and noise tolerance.';
        plotAcc();
    end

    % ---------- look and feel ----------
    function setTheme(nm)
        themeName = nm;
        T = AXC.(nm);
        for j = 1:numel(axAll)
            styleAx(axAll{j});
        end
        refreshAll();
        logMsg(['Plot theme: ' nm]);
    end

    function showPage(k)
        for j = 1:6
            if j == k
                page{j}.Visible = 'on';
                navBtn{j}.BackgroundColor = U.cyan;
                navBtn{j}.FontColor = U.ink;
            else
                page{j}.Visible = 'off';
                navBtn{j}.BackgroundColor = U.panel2;
                navBtn{j}.FontColor = U.fg;
            end
        end
    end

    function setLamps(n, finalColor)
        for j = 1:6
            if j <= n
                lamp{j}.BackgroundColor = U.cyan;
                lamp{j}.FontColor = U.ink;
            else
                lamp{j}.BackgroundColor = U.panel2;
                lamp{j}.FontColor = U.muted;
            end
        end
        if nargin > 1 && n >= 1
            lamp{n}.BackgroundColor = finalColor;
            lamp{n}.FontColor = U.ink;
        end
        drawnow;
    end

    function setStatus(str)
        sb.Text = str;
        drawnow limitrate;
    end

    function logMsg(str)
        logs{end+1,1} = sprintf('[%s]  %s',char(datetime('now','Format','HH:mm:ss')),str);
        logArea.Value = logs;
        try
            scroll(logArea,'bottom');
        catch
        end
    end

    function showGuide()
        g = sprintf(['1. Press keys (or type) to build a message. Letters in an ID are converted with the ID box.\n' ...
            '2. Optionally tick "Add AWGN noise" and set the SNR.\n' ...
            '3. TRANSMIT: encoder, channel, then (if Auto-decode is on) the decoder.\n' ...
            '4. Use the pages: Signals, Spectrum, Decoder internals, Results, Noise Lab, Log.\n' ...
            '5. "Inspect key #" picks which tone the Spectrum and Decoder pages show.\n' ...
            '6. View > Paper switches plots to white for report figures; File > Export saves PNGs.']);
        uialert(fig,g,'Quick guide','Icon','info');
    end

    function updateClock()
        try
            if ~isvalid(fig), return; end
            dt = datetime('now');
            dt.Format = 'HH:mm:ss';
            timeLbl.Text = char(dt);
            dt.Format = 'eeee, dd MMMM yyyy';
            dateLbl.Text = char(dt);
        catch
        end
    end

    function killClock()
        try
            stop(clockTimer);
            delete(clockTimer);
        catch
        end
    end

    function closeApp()
        stopAudio();
        killClock();
        delete(fig);
    end

end


%% ====================================================================
%                 DSP LIBRARY  (local functions, no toolboxes)
%  ====================================================================

function cfg = dtmf_config()
% All design parameters live here so the encoder and decoder agree.
cfg.fs       = 8000;    % Sampling frequency (Hz). Nyquist: fs > 2*1633 = 3266 Hz
cfg.tone_dur = 0.2;     % Duration of each key tone (s)
cfg.gap_dur  = 0.1;     % Silence between keys (s), lets the decoder find key boundaries
cfg.amp      = 0.45;    % Amplitude of EACH sine, so the sum peaks at 0.9 (no WAV clipping)

cfg.row_freqs = [697 770 852 941];      % Low-frequency group (Hz)
cfg.col_freqs = [1209 1336 1477 1633];  % High-frequency group (Hz)

% Keypad layout: row index selects low freq, column index selects high freq
cfg.keys = ['1' '2' '3' 'A';
            '4' '5' '6' 'B';
            '7' '8' '9' 'C';
            '*' '0' '#' 'D'];
end

function x = dtmf_encode_digit(key, cfg)
% Convert one keypad character into a DTMF signal.
%   x(t) = A*sin(2*pi*f_low*t) + A*sin(2*pi*f_high*t)
[r, c] = find(cfg.keys == key);          % locate the key in the 4x4 grid
if isempty(r)
    error('Key "%s" is not on the DTMF keypad.', key);
end
f_low  = cfg.row_freqs(r);               % frequency from the row
f_high = cfg.col_freqs(c);               % frequency from the column
N = round(cfg.fs * cfg.tone_dur);        % number of samples in the tone
n = 0:N-1;                               % sample indices
t = n / cfg.fs;                          % time of each sample (s)
x = cfg.amp * sin(2*pi*f_low*t) + cfg.amp * sin(2*pi*f_high*t);   % superposition
end

function [x, t] = dtmf_encode_sequence(seq, cfg)
% Encode a string of keys, with a silent gap after each one.
gap = zeros(1, round(cfg.fs * cfg.gap_dur));   % silence
x = [];
for k = 1:length(seq)
    x = [x, dtmf_encode_digit(seq(k), cfg), gap];  %#ok<AGROW>
end
t = (0:length(x)-1) / cfg.fs;                       % time axis for the whole signal
end

function X = my_fft(x)
% Radix-2 decimation-in-time FFT (recursive), written from scratch.
% Input length must be a power of 2.
x = x(:).';                       % force row vector
N = length(x);
if N == 1
    X = x;                        % a single sample is its own transform
    return;
end
if mod(N,2) ~= 0
    error('my_fft: length must be a power of 2 (got %d).', N);
end
E = my_fft(x(1:2:end));           % FFT of even-indexed samples
O = my_fft(x(2:2:end));           % FFT of odd-indexed samples
k = 0:N/2-1;
W = exp(-1j*2*pi*k/N);            % twiddle factors
X = [E + W.*O, E - W.*O];         % butterfly: combine the two halves
end

function [b, a] = my_bandpass(f0, Q, fs)
% Second-order (biquad) band-pass filter coefficients.
% f0 = centre frequency (Hz), Q = quality factor, fs = sampling rate (Hz)
w0    = 2*pi*f0/fs;          % centre frequency as an angle (radians per sample)
alpha = sin(w0)/(2*Q);       % controls the bandwidth
b = [ alpha, 0, -alpha ];            % numerator (feed-forward) coefficients
a = [ 1+alpha, -2*cos(w0), 1-alpha ];% denominator (feedback) coefficients
b = b / a(1);                % normalise so a(1) = 1
a = a / a(1);
end

function y = my_filter(b, a, x)
% Direct implementation of the difference equation (second-order):
% y[n] = b0*x[n] + b1*x[n-1] + b2*x[n-2] - a1*y[n-1] - a2*y[n-2]
N = length(x);
y = zeros(1, N);
x1 = 0; x2 = 0;      % previous inputs  x[n-1], x[n-2]  (start at zero)
y1 = 0; y2 = 0;      % previous outputs y[n-1], y[n-2]
for n = 1:N
    y0 = b(1)*x(n) + b(2)*x1 + b(3)*x2 - a(2)*y1 - a(3)*y2;
    x2 = x1;  x1 = x(n);      % shift the input memory
    y2 = y1;  y1 = y0;        % shift the output memory
    y(n) = y0;
end
end

function H = my_freqresp(b, a, f, fs)
% Evaluate the filter's frequency response H at frequencies f (Hz).
% H(f) = (b0 + b1 z^-1 + b2 z^-2) / (1 + a1 z^-1 + a2 z^-2),  z^-1 = exp(-j*2*pi*f/fs)
zinv = exp(-1j*2*pi*f/fs);
H = (b(1) + b(2)*zinv + b(3)*zinv.^2) ./ (a(1) + a(2)*zinv + a(3)*zinv.^2);
end

function P = my_goertzel(x, f, fs)
% Goertzel algorithm: power of signal x at frequency f (Hz).
% A digital resonator tuned to f. One real multiplication per sample.
coeff = 2*cos(2*pi*f/fs);    % the resonator constant for this frequency
s1 = 0;  s2 = 0;             % s[n-1] and s[n-2], start at zero
for n = 1:length(x)
    s  = x(n) + coeff*s1 - s2;   % resonator update
    s2 = s1;                     % shift memory
    s1 = s;
end
P = s1^2 + s2^2 - coeff*s1*s2;   % power at frequency f
end

function [starts, stops, E, thr] = dtmf_segment(x, cfg)
% Find the tone bursts in a long signal using short-time energy.
L   = round(0.010 * cfg.fs);       % frame length: 10 ms (80 samples)
nfr = floor(length(x) / L);        % number of whole frames
E = zeros(1, nfr);                 % energy of each frame
for m = 1:nfr
    seg  = x((m-1)*L + 1 : m*L);
    E(m) = mean(seg.^2);           % average power in this frame
end
thr    = 0.25 * max(E);            % threshold: 25% of the strongest frame
active = E > thr;                  % 1 = tone present, 0 = silence
d = diff([0, active, 0]);          % +1 where a burst begins, -1 just after it ends
fr_start = find(d ==  1);          % first active frame of each burst
fr_stop  = find(d == -1) - 1;      % last  active frame of each burst
keep = (fr_stop - fr_start + 1) >= 4;   % reject bursts shorter than 40 ms
starts = (fr_start(keep) - 1) * L + 1;  % frame number -> sample number
stops  =  fr_stop(keep) * L;
end

function [key, info] = dtmf_decode_digit(x, cfg, use_filter)
% Decode ONE tone segment x into a key.
% use_filter = true  -> band-pass filter each group first, then Goertzel
%            = false -> Goertzel directly on x
fs = cfg.fs;
N  = length(x);
if use_filter
    [bL, aL] = my_bandpass(sqrt(697*941),   1.5, fs);
    [bH, aH] = my_bandpass(sqrt(1209*1633), 2.0, fs);
    xL = my_filter(bL, aL, my_filter(bL, aL, x));   % low-group branch
    xH = my_filter(bH, aH, my_filter(bH, aH, x));   % high-group branch
else
    xL = x;  xH = x;
end
PL = zeros(1,4);  PH = zeros(1,4);
for i = 1:4
    PL(i) = my_goertzel(xL, cfg.row_freqs(i), fs);
    PH(i) = my_goertzel(xH, cfg.col_freqs(i), fs);
end
[~, r] = max(PL);       % strongest low frequency  -> row
[~, c] = max(PH);       % strongest high frequency -> column
key = cfg.keys(r, c);   % keypad lookup
info.amp_low  = 2*sqrt(PL)/N;      % amplitude = 2*sqrt(P)/N
info.amp_high = 2*sqrt(PH)/N;
info.row = r;  info.col = c;
end

function [digits, det] = dtmf_decode_sequence(x, cfg, use_filter)
% Decode a whole DTMF signal (many keys) into a character string.
x = x(:).';                                   % force row vector
[starts, stops, E, thr] = dtmf_segment(x, cfg);
trim = round(0.010 * cfg.fs);                 % cut 10 ms from each end of a burst
digits = '';
det.starts = starts;  det.stops = stops;  det.E = E;  det.thr = thr;
det.margin_dB = zeros(1, numel(starts));
for i = 1:numel(starts)
    seg = x(starts(i) + trim : stops(i) - trim);          % middle of the burst
    [key, info] = dtmf_decode_digit(seg, cfg, use_filter);
    digits(end+1) = key;                                  %#ok<AGROW>
    sl = sort(info.amp_low,  'descend');
    sh = sort(info.amp_high, 'descend');
    det.margin_dB(i) = min(20*log10(sl(1)/sl(2)), 20*log10(sh(1)/sh(2)));
end
end

function z = my_randn(n)
% Standard Gaussian random numbers (mean 0, std 1) using the Box-Muller method.
m  = ceil(n/2);                  % each pair of uniforms gives two Gaussians
u1 = 1 - rand(1, m);             % in (0,1] so log(u1) is finite
u2 = rand(1, m);
R  = sqrt(-2*log(u1));
z  = [R.*cos(2*pi*u2), R.*sin(2*pi*u2)];
z  = z(1:n);                     % keep exactly n numbers
end

function [y, noise] = my_awgn(x, snr_dB, Ps)
% Add white Gaussian noise to x at a chosen SNR (dB).
% Ps = signal power. If omitted, the mean power of x is used.
x = x(:).';
if nargin < 3
    Ps = mean(x.^2);
end
Pn    = Ps / 10^(snr_dB/10);        % noise power needed for this SNR
sigma = sqrt(Pn);                   % noise standard deviation
noise = sigma * my_randn(length(x));
y     = x + noise;
end

function s = text_to_dtmf(txt)
% Convert text (digits and letters) into a DTMF key string.
% Digits pass through. Letters are sent as 2-digit alphabet positions
% (A=01 ... Z=26) enclosed between '*' (start) and '#' (end).
% Example: '210220001XY' -> '210220001*2425#'
txt = upper(strtrim(txt));
s = '';
inLetters = false;
for ch = txt
    if ch >= 'A' && ch <= 'Z'
        if ~inLetters
            s = [s '*'];                       %#ok<AGROW>
            inLetters = true;
        end
        s = [s sprintf('%02d', ch - 'A' + 1)]; %#ok<AGROW>
    elseif ch >= '0' && ch <= '9'
        if inLetters
            s = [s '#'];                       %#ok<AGROW>
            inLetters = false;
        end
        s = [s ch];                            %#ok<AGROW>
    elseif ch == ' '
        continue;
    else
        error('Unsupported character "%s". Use digits and letters only.', ch);
    end
end
if inLetters
    s = [s '#'];
end
end

function txt = dtmf_to_text(s)
% Reverse of text_to_dtmf: '210220001*2425#' -> '210220001XY'
txt = '';
i = 1;  n = length(s);
inLetters = false;
while i <= n
    ch = s(i);
    if ch == '*'
        inLetters = true;   i = i + 1;
    elseif ch == '#'
        inLetters = false;  i = i + 1;
    elseif inLetters
        if i+1 <= n && all(isstrprop(s(i:i+1), 'digit'))
            v = str2double(s(i:i+1));
            if v >= 1 && v <= 26
                txt(end+1) = char('A' + v - 1);  %#ok<AGROW>
            else
                txt(end+1) = '?';                %#ok<AGROW>
            end
            i = i + 2;
        else
            txt(end+1) = '?';  i = i + 1;        %#ok<AGROW>
        end
    else
        txt(end+1) = ch;  i = i + 1;             %#ok<AGROW>
    end
end
end