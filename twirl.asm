.686
.xmm
.model flat
.code
assume fs:nothing
; Render scheduling runs once per 60 Hz simulation tick.
pass_count equ 52
pending_rate equ 56
saved_rate equ 60
config_path equ 590400h
sample_rate equ 590c00h
frame_remainder equ 590c04h
previous_remainder equ 590c08h
weight_numerator equ 590c0ch
skip_interpolation equ 590c10h
display_rate equ 590c14h
; History tables live past the rate variables so no slot can overwrite them.
sprite_cache equ 591000h
sprite_slot_mask equ 4095
camera_cache equ 15b1000h
twirl_cache equ 15b2000h
poses_va equ 0fb6000h
get_module_handle_w equ 0d34094h
get_proc_address equ 0d340b0h

startcode:
; Called by JMP at the start of each native render pass.
push eax
push edx
call phasebase
phasebase:
pop edx
add edx, 1000h - (phasebase-startcode)
mov [edx],edi
mov eax,fs:[24h]
mov [edx+16],eax
cmp edi,[edx+pass_count]
jne same_tick
inc dword ptr [edx+4]
same_tick:
; j is the 1-based position of this render pass in the current tick.
; The previous pose's weight is 1 - (j * 60 - previous remainder) / FPS.
mov eax,[edx+pass_count]
sub eax,edi
inc eax
imul eax,eax,-60
add eax,[edx+sample_rate]
add eax,[edx+previous_remainder]
mov [edx+weight_numerator],eax
test eax,eax
sete al
movzx eax,al
cmp dword ptr [edx+pass_count],1
jne set_skip_flag
cmp dword ptr [edx+sample_rate],60
je set_skip_flag
; A fractional preset can have only one pass in a tick. Retain its history.
xor eax,eax
set_skip_flag:
mov [edx+skip_interpolation],eax
xor eax,eax
mov [edx+8],eax
mov [edx+12],eax
pop edx
pop eax
fld dword ptr [ebp-18h]
push ecx
mov ecx,esi
fstp dword ptr [esp]
db 0e9h
dd 11111111h

db 'PROJ'
pushad
lea edi,[ebp-0a0h]
call projected_draw
mov [esp+24],edi
popad
push 4
db 0e9h
dd 22222222h

db 'WRLD'
pushad
lea edi,[esi+0de0h]
mov ecx,1
call process_matrix
mov [esp+4],edi
popad
push 4
db 0e9h
dd 33333333h

projected_draw:
call camerabase
camerabase:
pop ebx
add ebx,1000h-(camerabase-startcode)
mov eax,fs:[24h]
cmp eax,[ebx+16]
jne projection_done
mov eax,[edi+12]
or eax,[edi+28]
or eax,[edi+44]
and eax,7fffffffh
mov [ebx+28],eax
jz local_projection
cmp dword ptr [esi+4f8h],0
jne local_projection
inc dword ptr [ebx+8]
cmp dword ptr [ebx+skip_interpolation],0
jne projection_done
push edi
lea edi,[esi+0de0h]
mov ecx,2
call process_matrix
movups xmm0,[edi+48]
movups xmm1,[esi+0e10h]
subps xmm0,xmm1
pop edi
; Translate object motion into clip coordinates using the same view as the level geometry.
movaps xmm1,xmm0
shufps xmm1,xmm1,0
mulps xmm1,[esi+0e80h]
movaps xmm2,xmm0
shufps xmm2,xmm2,55h
mulps xmm2,[esi+0e90h]
addps xmm1,xmm2
shufps xmm0,xmm0,0aah
mulps xmm0,[esi+0ea0h]
addps xmm1,xmm0
movups xmm0,[edi+48]
addps xmm1,xmm0
mov eax,[ebx-0d490ch]
mov ecx,eax
shr ecx,4
and ecx,63
shl ecx,6
lea edx,[ebx+ecx+camera_cache]
movups xmm0,[esi+0eb0h]
mov ecx,[ebx+4]
cmp [edx],ecx
je camera_ready
push eax
mov eax,[ebx+pass_count]
cmp [ebx],eax
pop eax
jne camera_copy
dec ecx
cmp [edx],ecx
jne camera_reset
cmp [edx+4],eax
jne camera_reset
movups xmm2,[edx+32]
jmp camera_save
camera_reset:
movaps xmm2,xmm0
camera_save:
movups [edx+16],xmm2
movups [edx+32],xmm0
mov [edx+4],eax
mov ecx,[ebx+4]
mov [edx],ecx
camera_ready:
cmp [edx+4],eax
jne camera_copy
movups xmm2,[edx+32]
cmpeqps xmm2,xmm0
movmskps ecx,xmm2
cmp ecx,15
jne camera_copy
movups xmm2,[edx+16]
subps xmm2,xmm0
movaps xmm3,xmm2
mulps xmm3,xmm3
mov ecx,16
cvtsi2ss xmm4,ecx
shufps xmm4,xmm4,0
cmpleps xmm3,xmm4
movmskps ecx,xmm3
cmp ecx,15
jne camera_copy
cvtsi2ss xmm3,dword ptr [ebx+weight_numerator]
cvtsi2ss xmm4,dword ptr [ebx+sample_rate]
divss xmm3,xmm4
shufps xmm3,xmm3,0
mulps xmm2,xmm3
addps xmm1,xmm2
inc dword ptr [ebx+48]
camera_copy:
movups xmm2,[edi]
movups xmm3,[edi+16]
movups xmm4,[edi+32]
lea edi,[ebx+128]
movups [edi],xmm2
movups [edi+16],xmm3
movups [edi+32],xmm4
movups [edi+48],xmm1
projection_done:
ret
local_projection:
xor ecx,ecx
jmp process_matrix

; EDI points to a source matrix, ESI to the renderer. Return a render-only copy.
process_matrix:
call matrixbase
matrixbase:
pop ebx
add ebx,1000h - (matrixbase-startcode)
mov eax,fs:[24h]
cmp eax,[ebx+16]
jne finish
test ecx,ecx
jnz check_world_draw
; Screen-space UI uses an orthographic matrix with constant clip W.
mov eax,[edi+12]
or eax,[edi+28]
or eax,[edi+44]
and eax,7fffffffh
mov [ebx+28],eax
test eax,eax
jnz check_world_draw
inc dword ptr [ebx+32]
check_world_draw:
cmp dword ptr [ebx+40],0
je finish
cmp ecx,2
je count_done
inc dword ptr [ebx+ecx*4+8]
count_done:
cmp dword ptr [ebx+skip_interpolation],0
jne finish
; Track occurrences within a render state and view, independent of global draw order.
push ebp
push esi
mov ebp,[esi+928h]
mov esi,[ebx-0d490ch]
mov eax,ebp
ror eax,4
xor eax,[ebx+40]
xor eax,esi
imul eax,eax,045d9f3bh
xor eax,ecx
mov edx,eax
shr edx,16
xor eax,edx
and eax,1fffh
shl eax,5
lea edx,[ebx+eax+150000h]
mov eax,[ebx+4]
cmp [edx],eax
jne group_start
mov eax,[ebx]
cmp [edx+4],eax
jne group_start
cmp [edx+8],ebp
jne cache_miss
cmp [edx+12],esi
jne cache_miss
cmp [edx+16],ecx
jne cache_miss
jmp group_ready
group_start:
mov eax,[ebx+4]
mov [edx],eax
mov eax,[ebx]
mov [edx+4],eax
mov [edx+8],ebp
mov [edx+12],esi
mov [edx+16],ecx
mov dword ptr [edx+20],0
group_ready:
mov eax,[edx+20]
inc dword ptr [edx+20]
push eax
imul eax,eax,061c88647h
sub edx,ebx
shr edx,5
xor eax,edx
and eax,3fffh
shl eax,8
lea edx,[ebx+eax+190000h]
pop eax
cmp [edx+48],esi
jne new_slot
cmp [edx+52],ecx
jne new_slot
cmp [edx+56],eax
je slot_ready
new_slot:
mov [edx+48],esi
mov [edx+52],ecx
mov [edx+56],eax
mov dword ptr [edx],0
slot_ready:
mov eax,[ebx+40]
cmp eax,[edx+60]
je owner_ready
mov [edx+60],eax
mov dword ptr [edx],0
owner_ready:
mov eax,ebp
pop esi
pop ebp
jmp lookup_done
cache_miss:
pop esi
pop ebp
jmp finish
lookup_done:
push eax
mov eax,[ebx+pass_count]
cmp [ebx],eax
pop eax
jne second_pass
mov ecx,[ebx+4]
dec ecx
cmp [edx],ecx
jne reset_history
cmp [edx+4],eax
jne reset_history
movups xmm0,[edx+32]
lea ecx,[edx+112]
jmp save_current
reset_history:
movups xmm0,[edi+48]
mov ecx,edi
save_current:
movups xmm1,[ecx]
movups xmm2,[ecx+16]
movups xmm3,[ecx+32]
movups [edx+64],xmm1
movups [edx+80],xmm2
movups [edx+96],xmm3
movups xmm1,[edi]
movups xmm2,[edi+16]
movups xmm3,[edi+32]
movups [edx+112],xmm1
movups [edx+128],xmm2
movups [edx+144],xmm3
movups [edx+16],xmm0
movups xmm0,[edi+48]
movups [edx+32],xmm0
mov [edx+4],eax
mov ecx,[ebx+4]
mov [edx],ecx
second_pass:
cmp [edx+4],eax
jne finish
mov ecx,[ebx+4]
cmp [edx],ecx
jne finish
movups xmm0,[edi+48]
movups xmm1,[edx+32]
cmpeqps xmm1,xmm0
movmskps ecx,xmm1
cmp ecx,15
jne finish
movups xmm1,[edx+16]
subps xmm1,xmm0
movaps xmm2,xmm1
mulps xmm2,xmm2
mov eax,16
cmp dword ptr [ebx+28],0
jne limit_ready
cmp dword ptr [edx+52],1
jne limit_ready
mov eax,4096
limit_ready:
cvtsi2ss xmm3,eax
shufps xmm3,xmm3,0
cmpleps xmm2,xmm3
movmskps ecx,xmm2
cmp ecx,15
jne finish
movmskps ecx,xmm1
movaps xmm2,xmm1
xorps xmm3,xmm3
cmpeqps xmm2,xmm3
movmskps ecx,xmm2
cmp ecx,15
jne moving_matrix
cmp dword ptr [ebx+28],0
jne finish
moving_matrix:
inc dword ptr [ebx+20]
cvtsi2ss xmm2,dword ptr [ebx+weight_numerator]
cvtsi2ss xmm3,dword ptr [ebx+sample_rate]
divss xmm2,xmm3
shufps xmm2,xmm2,0
mulps xmm1,xmm2
addps xmm0,xmm1
cmp dword ptr [ebx+28],0
jne copy_basis
; Interpolate a screen element's basis only while both draws still agree on its current matrix.
movaps xmm4,xmm2
xor ecx,ecx
screen_basis:
movups xmm1,[edi+ecx]
movups xmm3,[edx+ecx+112]
cmpeqps xmm3,xmm1
movmskps eax,xmm3
cmp eax,15
jne finish
movups xmm3,[edx+ecx+64]
subps xmm3,xmm1
mulps xmm3,xmm4
addps xmm3,xmm1
movups [ebx+ecx+64],xmm3
add ecx,16
cmp ecx,48
jb screen_basis
inc dword ptr [ebx+44]
lea edi,[ebx+64]
movups [edi+48],xmm0
ret
copy_basis:
movups xmm1,[edi]
movups xmm2,[edi+16]
movups xmm3,[edi+32]
lea edi,[ebx+64]
movups [edi],xmm1
movups [edi+16],xmm2
movups [edi+32],xmm3
movups [edi+48],xmm0
finish:
ret

db 'VERT'
push ebx
push ecx
lea ecx,[edi+10h]
pushad
call sprite_data
mov [esp+24],ecx
popad
db 0e9h
dd 44444444h

; Cache the last two native sprite uploads. Only blend XY within continuous atlas regions.
sprite_data:
call vertexbase
vertexbase:
pop ebx
add ebx,1000h-(vertexbase-startcode)
mov eax,fs:[24h]
cmp eax,[ebx+16]
jne vertex_exit
cmp dword ptr [edi+8],8
jne ordinary_sprite
mov eax,[ecx+8]
shr eax,12
cmp eax,03f7dbh
jne ordinary_sprite
mov eax,[ecx+12]
shr eax,12
cmp eax,03f7e9h
jne ordinary_sprite
mov eax,[ecx+24]
shr eax,12
cmp eax,03f7afh
jne ordinary_sprite
mov eax,[ecx+28]
shr eax,12
cmp eax,03f019h
jne ordinary_sprite
mov eax,[ecx+40]
shr eax,12
cmp eax,03f7b3h
jne ordinary_sprite
mov eax,[ecx+44]
shr eax,12
cmp eax,03f019h
jne ordinary_sprite
jmp twirl_sprite
ordinary_sprite:
cmp dword ptr [ebx+28],0
je vertex_exit
cmp dword ptr [ebx+skip_interpolation],0
jne vertex_exit
test dword ptr [edi+8],7
jnz vertex_exit
mov esi,ecx
mov eax,[edi+8]
cmp eax,128
ja vertex_exit
test eax,eax
jz vertex_exit
mov edx,esi
shr edx,4
mov ecx,edx
shr ecx,8
xor edx,ecx
and edx,sprite_slot_mask
imul edx,4128
lea edx,[ebx+edx+sprite_cache]
push eax
mov eax,[ebx+pass_count]
cmp [ebx],eax
pop eax
jne vertex_blend
mov ecx,[ebx+4]
cmp [edx],ecx
je vertex_blend
dec ecx
cmp [edx],ecx
jne vertex_reset
cmp [edx+4],esi
jne vertex_reset
cmp [edx+8],eax
jne vertex_reset
mov ecx,[ebx+40]
cmp [edx+4112],ecx
jne vertex_reset
mov dword ptr [edx+12],1
jmp vertex_store
vertex_reset:
mov dword ptr [edx+12],0
vertex_store:
mov ecx,[ebx+40]
mov [edx+4112],ecx
mov ecx,[ebx+4]
mov [edx],ecx
mov [edx+4],esi
mov [edx+8],eax
shl eax,4
xor ecx,ecx
vertex_copy:
movups xmm0,[edx+ecx+2064]
movups [edx+ecx+16],xmm0
movups xmm0,[esi+ecx]
movups [edx+ecx+2064],xmm0
add ecx,16
cmp ecx,eax
jb vertex_copy
vertex_blend:
cmp [edx+4],esi
jne vertex_exit
mov eax,[ebx+4]
cmp [edx],eax
jne vertex_exit
cmp dword ptr [edx+12],1
jne vertex_exit
mov eax,[edi+8]
cmp [edx+8],eax
jne vertex_exit
shl eax,4
cvtsi2ss xmm4,dword ptr [ebx+weight_numerator]
cvtsi2ss xmm3,dword ptr [ebx+sample_rate]
divss xmm4,xmm3
shufps xmm4,xmm4,0
mov ecx,1
cvtsi2ss xmm5,ecx
shufps xmm5,xmm5,0
mov ecx,1024
cvtsi2ss xmm6,ecx
shufps xmm6,xmm6,0
xor ecx,ecx
vertex_loop:
movups xmm0,[esi+ecx]
movups xmm1,[edx+ecx+2064]
cmpeqps xmm1,xmm0
movmskps edi,xmm1
cmp edi,15
jne sprite_discontinuity
movups xmm1,[edx+ecx+16]
subps xmm1,xmm0
movaps xmm2,xmm1
mulps xmm2,xmm2
movaps xmm3,xmm2
cmpleps xmm2,xmm5
movmskps edi,xmm2
cmp edi,15
jne sprite_discontinuity
mulps xmm3,xmm6
cmpleps xmm3,xmm5
movmskps edi,xmm3
and edi,12
cmp edi,12
jne sprite_discontinuity
mulps xmm1,xmm4
addps xmm1,xmm0
movlhps xmm1,xmm0
; Insert only interpolated XY; preserve the current texture coordinates.
movhlps xmm2,xmm0
movlhps xmm1,xmm2
movaps xmm0,xmm1
movups [ebx+ecx+41000h],xmm0
add ecx,16
cmp ecx,eax
jb vertex_loop
jmp vertex_submit
sprite_discontinuity:
and ecx,0ffffff80h
push eax
lea eax,[ecx+128]
sprite_restore:
movups xmm0,[esi+ecx]
movups [ebx+ecx+41000h],xmm0
add ecx,16
cmp ecx,eax
jb sprite_restore
pop eax
inc dword ptr [ebx+36]
cmp ecx,eax
jb vertex_loop
vertex_submit:
lea ecx,[ebx+41000h]
inc dword ptr [ebx+24]
ret
vertex_exit:
lea ecx,[edi+10h]
ret

db 'ENT1'
sub esp,16
push eax
push edx
call pcENT1
pcENT1:
pop eax
add eax,1000h-(pcENT1-startcode)
mov edx,fs:[24h]
cmp edx,[eax+16]
jne doneENT1
mov edx,[eax+40]
mov [esp+8],edx
mov [eax+40],ecx
doneENT1:
pop edx
pop eax
sub esp,0ch
fst dword ptr [esp+8]
db 0e9h
dd 055555555h

db 'ENT2'
sub esp,16
push eax
push edx
call pcENT2
pcENT2:
pop eax
add eax,1000h-(pcENT2-startcode)
mov edx,fs:[24h]
cmp edx,[eax+16]
jne doneENT2
mov edx,[eax+40]
mov [esp+8],edx
mov [eax+40],ecx
doneENT2:
pop edx
pop eax
sub esp,0ch
fstp dword ptr [esp+8]
db 0e9h
dd 056565656h

db 'EXT1'
push eax
push edx
call pcEXT1
pcEXT1:
pop eax
add eax,1000h-(pcEXT1-startcode)
mov edx,fs:[24h]
cmp edx,[eax+16]
jne doneEXT1
mov edx,[esp+8]
mov [eax+40],edx
doneEXT1:
pop edx
pop eax
add esp,16
mov eax,[edi]
mov edx,[eax+31ch]
db 0e9h
dd 057575757h

db 'EXT2'
push eax
push edx
call pcEXT2
pcEXT2:
pop eax
add eax,1000h-(pcEXT2-startcode)
mov edx,fs:[24h]
cmp edx,[eax+16]
jne doneEXT2
mov edx,[esp+8]
mov [eax+40],edx
doneEXT2:
pop edx
pop eax
add esp,16
mov edx,[esi]
mov eax,[edx+31ch]
db 0e9h
dd 058585858h

; The fade mesh has eight distinct UV pairs. Keep its history separate from the HUD.
twirl_sprite:
cmp dword ptr [ebx+skip_interpolation],0
jne vertex_exit
lea edx,[ebx+twirl_cache]
mov eax,[ebx+4]
push eax
mov eax,[ebx+pass_count]
cmp [ebx],eax
pop eax
jne twirl_blend
cmp [edx],eax
je twirl_blend
dec eax
cmp [edx],eax
sete al
movzx eax,al
mov [edx+4],eax
mov eax,[ebx+4]
mov [edx],eax
xor eax,eax
twirl_store:
movups xmm0,[edx+eax+144]
movups [edx+eax+16],xmm0
movups xmm0,[ecx+eax]
movups [edx+eax+144],xmm0
add eax,16
cmp eax,128
jb twirl_store
twirl_blend:
mov eax,[ebx+4]
cmp [edx],eax
jne vertex_exit
cmp dword ptr [edx+4],1
jne vertex_exit
cvtsi2ss xmm4,dword ptr [ebx+weight_numerator]
cvtsi2ss xmm3,dword ptr [ebx+sample_rate]
divss xmm4,xmm3
shufps xmm4,xmm4,0
xor eax,eax
twirl_vertices:
movups xmm0,[ecx+eax]
movups xmm1,[edx+eax+144]
cmpeqps xmm1,xmm0
movmskps esi,xmm1
cmp esi,15
jne vertex_exit
movups xmm1,[edx+eax+16]
subps xmm1,xmm0
mulps xmm1,xmm4
addps xmm1,xmm0
movhlps xmm2,xmm0
movlhps xmm1,xmm2
movups [edx+eax+272],xmm1
add eax,16
cmp eax,128
jb twirl_vertices
inc dword ptr [edx+8]
lea ecx,[edx+272]
ret

db 'RATE'
pushfd
pushad
call rate_base
rate_base:
pop ebx
add ebx,1000h-(rate_base-startcode)
cmp dword ptr [ebx+pass_count],0
jne rate_ready
call read_rate
mov [ebx+pending_rate],eax
mov [ebx+saved_rate],eax
call query_refresh
rate_ready:
; Keep every pass in the batch on the same rate. Carry the fractional frame
; remainder between ticks so 144 Hz can alternate two and three passes.
mov eax,[ebx+saved_rate]
call rate_value
call display_limit
cmp eax,edx
cmova eax,edx
cmp eax,[ebx+sample_rate]
je have_sample_rate
mov [ebx+sample_rate],eax
mov dword ptr [ebx+frame_remainder],0
have_sample_rate:
mov edx,[ebx+frame_remainder]
mov [ebx+previous_remainder],edx
add eax,edx
xor edx,edx
mov ecx,60
div ecx
mov [ebx+frame_remainder],edx
mov [ebx+pass_count],eax
mov [esp],eax
popad
popfd
db 0e9h
dd 059595959h

read_rate:
mov eax,kernel_name-startcode
lea eax,[ebx+eax-1000h]
push eax
call dword ptr [ebx+get_module_handle_w-poses_va]
test eax,eax
jz default_rate
mov esi,eax
mov eax,env_function-startcode
lea eax,[ebx+eax-1000h]
push eax
push esi
call dword ptr [ebx+get_proc_address-poses_va]
test eax,eax
jz default_rate
; Reserve room for LOCALAPPDATA, the filename and the terminating null.
lea edi,[ebx+config_path]
push 1000
push edi
mov ecx,local_app_data-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
call eax
test eax,eax
jz config_done
cmp eax,1000
jae config_done
lea edx,[edi+eax*2]
mov ecx,config_filename-startcode
lea ecx,[ebx+ecx-1000h]
copy_name:
mov ax,[ecx]
mov [edx],ax
add edx,2
add ecx,2
test ax,ax
jne copy_name
mov eax,profile_function-startcode
lea eax,[ebx+eax-1000h]
push eax
push esi
call dword ptr [ebx+get_proc_address-poses_va]
test eax,eax
jz config_done
push edi
push 60
mov ecx,fps_key-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
mov ecx,fps_section-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
call eax
mov edx,fps_values-startcode
lea edx,[ebx+edx-1000h]
mov ecx,1
find_rate:
cmp eax,[edx]
je rate_found
add edx,12
inc ecx
cmp ecx,fps_rate_count
jbe find_rate
jmp default_rate
rate_found:
mov eax,ecx
ret
config_done:
mov word ptr [ebx+config_path],0
default_rate:
mov eax,1
ret

; Convert the menu's 1-based selection to its numeric FPS.
rate_value:
dec eax
imul eax,eax,12
mov edx,fps_values-startcode
add eax,edx
mov eax,[ebx+eax-1000h]
ret

display_limit:
mov edx,[ebx+display_rate]
cmp edx,60
jae display_limit_ready
mov edx,60
display_limit_ready:
ret

; Read the primary desktop refresh rate without changing the display mode.
query_refresh:
push esi
push edi
mov eax,gdi_name-startcode
lea eax,[ebx+eax-1000h]
push eax
call dword ptr [ebx+get_module_handle_w-poses_va]
test eax,eax
jz refresh_done
mov ecx,caps_function-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
push eax
call dword ptr [ebx+get_proc_address-poses_va]
test eax,eax
jz refresh_done
mov edi,eax
push 0
call dword ptr [ebx+0d3462ch-poses_va]
test eax,eax
jz refresh_done
mov esi,eax
push 116
push esi
call edi
mov [ebx+display_rate],eax
push esi
push 0
call dword ptr [ebx+0d34630h-poses_va]
refresh_done:
pop edi
pop esi
ret

gdi_name dw 'g','d','i','3','2','.','d','l','l',0
caps_function db 'GetDeviceCaps',0

kernel_name dw 'k','e','r','n','e','l','3','2','.','d','l','l',0
env_function db 'GetEnvironmentVariableW',0
profile_function db 'GetPrivateProfileIntW',0
local_app_data dw 'L','O','C','A','L','A','P','P','D','A','T','A',0
config_filename dw 92,'R','a','y','m','a','n','N','a','t','i','v','e','F','P','S','.','i','n','i',0
fps_key dw 'F','P','S',0
fps_section dw 'R','e','n','d','e','r',0
db 'FTXT'
pushfd
pushad
call menu_text_base
menu_text_base:
pop ebx
add ebx,1000h-(menu_text_base-startcode)
call show_fps
popad
popfd
push ecx
mov eax,esp
mov dword ptr [eax],0ccf35581h
db 0e9h
dd 060606060h

db 'FEVT'
cmp eax,09c8b4ab5h
je select_fps
cmp eax,016833528h
je select_fps
cmp eax,0d12a642ch
db 0e9h
dd 061616161h

select_fps:
pushad
call selection_base
selection_base:
pop ebx
add ebx,1000h-(selection_base-startcode)
mov ecx,[ebx+pending_rate]
cmp eax,09c8b4ab5h
je decrease_fps
cmp ecx,fps_rate_count
jae selection_done
inc ecx
jmp fps_changed
decrease_fps:
cmp ecx,1
jbe selection_done
dec ecx
fps_changed:
mov [ebx+pending_rate],ecx
call show_fps
selection_done:
popad
db 0e9h
dd 062626262h

db 'FSAV'
pushfd
pushad
call save_base
save_base:
pop ebx
add ebx,1000h-(save_base-startcode)
cmp eax,0c06d4a74h
je accept_fps
cmp eax,0d9017a4ch
jne save_done
mov eax,[ebx+saved_rate]
mov [ebx+pending_rate],eax
jmp save_done
accept_fps:
call save_pending_fps
save_done:
popad
popfd
mov ecx,[esi+4]
cmp ecx,ebx
db 0e9h
dd 063636363h

; The title and pause menus have separate handlers for the same buttons.
db 'FACT'
call check_accept
db 0e9h
dd 064646464h

db 'PACT'
call check_accept
db 0e9h
dd 065656565h

db 'A4DT'
call check_accept
db 0e9h
dd 068686868h

db 'AB2T'
call check_accept
db 0e9h
dd 069696969h

check_accept:
cmp dword ptr [eax],0c06d4a74h
jne options_button_done
pushfd
pushad
call actual_accept_base
actual_accept_base:
pop ebx
add ebx,1000h-(actual_accept_base-startcode)
call save_pending_fps
popad
popfd
options_button_done:
ret

db 'FCAN'
call check_cancel
db 0e9h
dd 066666666h

db 'PCAN'
call check_cancel
db 0e9h
dd 067676767h

db 'C4DT'
call check_cancel
db 0e9h
dd 06a6a6a6ah

db 'CB2T'
call check_cancel
db 0e9h
dd 06b6b6b6bh

check_cancel:
cmp dword ptr [eax],0d9017a4ch
jne cancel_done
pushfd
pushad
call cancel_base
cancel_base:
pop ebx
add ebx,1000h-(cancel_base-startcode)
mov eax,[ebx+saved_rate]
mov [ebx+pending_rate],eax
popad
popfd
cancel_done:
ret

save_pending_fps:
mov eax,[ebx+pending_rate]
cmp eax,[ebx+saved_rate]
je pending_done
; Apply the selection for this session even if writing the INI fails.
mov [ebx+saved_rate],eax
call write_fps
call query_refresh
pending_done:
ret

show_fps:
push 0
push 006ab8cbbh
mov ecx,[esi+4]
lea eax,[ebx+05d45e0h-poses_va]
call eax
test eax,eax
jz text_done
push edi
push ebp
mov ebp,eax
sub esp,20
mov edi,esp
xor eax,eax
mov [edi],eax
mov [edi+4],eax
mov [edi+8],eax
mov dword ptr [edi+12],0ffffffh
mov [edi+16],eax
mov eax,[ebx+pending_rate]
call rate_value
call display_limit
mov ecx,fps_format-startcode
cmp eax,edx
jbe fps_format_ready
mov ecx,limited_fps_format-startcode
fps_format_ready:
push edx
push eax
lea eax,[ebx+ecx-1000h]
push eax
push edi
lea eax,[ebx+04085b0h-poses_va]
call eax
add esp,16
mov ecx,ebp
mov eax,[ecx]
push edi
call dword ptr [eax+9ch]
cmp dword ptr [edi+16],0
jne text_cleanup
push dword ptr [edi]
mov ecx,edi
lea eax,[ebx+0407ce0h-poses_va]
call eax
text_cleanup:
add esp,20
pop ebp
pop edi
text_done:
ret

write_fps:
cmp word ptr [ebx+config_path],0
je write_failed
mov eax,kernel_name-startcode
lea eax,[ebx+eax-1000h]
push eax
call dword ptr [ebx+get_module_handle_w-poses_va]
test eax,eax
jz write_failed
mov ecx,write_profile-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
push eax
call dword ptr [ebx+get_proc_address-poses_va]
test eax,eax
jz write_failed
lea ecx,[ebx+config_path]
push ecx
mov ecx,[ebx+pending_rate]
dec ecx
mov edx,fps_values-startcode
lea edx,[ebx+edx-1000h]
imul ecx,ecx,12
lea ecx,[edx+ecx+4]
push ecx
mov ecx,fps_key-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
mov ecx,fps_section-startcode
lea ecx,[ebx+ecx-1000h]
push ecx
call eax
ret
write_failed:
xor eax,eax
ret

fps_format db '%d FPS',0
limited_fps_format db '%d (max %d)',0
write_profile db 'WritePrivateProfileStringW',0
fps_values:
dd 60
dw '6','0',0,0
dd 75
dw '7','5',0,0
dd 90
dw '9','0',0,0
dd 100
dw '1','0','0',0
dd 120
dw '1','2','0',0
dd 144
dw '1','4','4',0
dd 160
dw '1','6','0',0
dd 165
dw '1','6','5',0
dd 170
dw '1','7','0',0
dd 175
dw '1','7','5',0
dd 180
dw '1','8','0',0
dd 200
dw '2','0','0',0
dd 240
dw '2','4','0',0
dd 280
dw '2','8','0',0
dd 300
dw '3','0','0',0
dd 360
dw '3','6','0',0
dd 480
dw '4','8','0',0
dd 500
dw '5','0','0',0
dd 540
dw '5','4','0',0
fps_rate_count equ ($-fps_values)/12
end
