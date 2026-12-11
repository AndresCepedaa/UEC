#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include "xparameters.h"
#include "xgpio.h"
#include "xscugic.h"
#include "xil_exception.h"
#include "xil_printf.h"
#include "qrcodegen.h"
#define XPAR_BUTTONS_DEVICE_ID  XPAR_BTNS_GPIO_DEVICE_ID
#define XPAR_SWITCHES_DEVICE_ID XPAR_SWS_GPIO_DEVICE_ID

/************************** Constantes Matérielles *****************************/
#define INTC_DEVICE_ID          XPAR_PS7_SCUGIC_0_DEVICE_ID
#define INTC_PUSH_INTERRUPT_ID  XPAR_FABRIC_GPIO_0_VEC_ID

// Device IDs (vérifie la casse exacte dans ton xparameters.h si besoin)
#define MASK_GPIO_DEVICE_ID     XPAR_MASK_DEVICE_ID
#define PUSH_CHANNEL            1
#define SWITCH_CHANNEL          1
#define MASK_GPIO_CHANNEL       1

// Masques des boutons poussoirs sur la ZedBoard
#define BTN_CENTER_MASK         0x01  // P16 -> Reset
#define BTN_UP_MASK             0x10  // T18 -> Générer la séquence

// Paramètres QR Code Version 2 - Niveau LOW
#define QR_VERSION              2
#define QR_SIZE                 25
#define QR_TOTAL_BITS           352   // 34 octets données + 10 octets Reed-Solomon = 44 octets (352 bits)
#define NOIR                    1
#define BLANC                   0

/************************** Variables Globales *********************************/
XGpio push, swtch;
XGpio mask_gpio;     // AXI GPIO 32 bits nommé "mask"
static XScuGic Intc;

// Séquence linéaire des 352 bits (Données + Reed-Solomon), remplie avec NOIR ou BLANC
uint8_t sequence_donnees[QR_TOTAL_BITS];

// Drapeaux d'interruption
volatile bool flag_generate_qr = false;
volatile bool flag_reset_qr    = false;

// Lien à encoder (max 32 caractères avec minuscules, ou max 47 en MAJUSCULES)
const char *mon_lien = "https://www.zedboard.org";

/************************** Prototypes *****************************************/
int  SetupInterruptSystem(void);
void pushIsr(void *InstancePtr);
void ResetSequenceEtGpio(void);
void GenererEtEnvoyerSequence(const char *texte, uint8_t sw_val_8bit);
void EcrireDansGpioMask(uint8_t masque_8bit);

/************************** Main ***********************************************/
int main() {
    xil_printf("-- Demarrage QR Code Version 2 (ECC LOW -> AXI GPIO 'mask' 32 bits) --\r\n");

    // Initialisation des GPIO
    XGpio_Initialize(&swtch,     XPAR_SWITCHES_DEVICE_ID);
    XGpio_Initialize(&push,      XPAR_BUTTONS_DEVICE_ID);
    XGpio_Initialize(&mask_gpio, MASK_GPIO_DEVICE_ID);

    // Configuration des directions (0 = Sortie, 1 = Entrée)
    XGpio_SetDataDirection(&swtch,     SWITCH_CHANNEL,    0xFF);       // Entrée (8 switches)
    XGpio_SetDataDirection(&push,      PUSH_CHANNEL,      0x1F);       // Entrée (5 boutons)
    XGpio_SetDataDirection(&mask_gpio, MASK_GPIO_CHANNEL, 0x00000000); // Sortie (32 bits)

    ResetSequenceEtGpio();

    if (SetupInterruptSystem() != XST_SUCCESS) {
        xil_printf("Erreur initialisation interruptions\r\n");
        return -1;
    }

    xil_printf("Pret : BTNU (T18) = Generer & Envoyer | BTNC (P16) = Reset\r\n");

    while (1) {
        // 1. Bouton RESET (BTNC - P16)
        if (flag_reset_qr) {
            flag_reset_qr = false;
            ResetSequenceEtGpio();
            xil_printf("[RESET] Sequence remise a BLANC et GPIO 'mask' remis a 0.\r\n");
        }

        // 2. Bouton UP (BTNU - T18)
        if (flag_generate_qr) {
            flag_generate_qr = false;

            // Lecture de la valeur 8 bits des switches (sélection du masque)
            uint8_t sw_value_8bit = (uint8_t)(XGpio_DiscreteRead(&swtch, SWITCH_CHANNEL) & 0xFF);
            xil_printf("\r\n[BTNU] Switches (8 bits) = 0x%02X (Masque QR = %d)\r\n",
                       sw_value_8bit, (sw_value_8bit & 0x07));

            GenererEtEnvoyerSequence(mon_lien, sw_value_8bit);
        }
    }

    return 0;
}

/************************** Fonctions QR Code & GPIO ***************************/

void ResetSequenceEtGpio(void) {
    for (int i = 0; i < QR_TOTAL_BITS; i++) {
        sequence_donnees[i] = BLANC;
    }
    // Remet le bus 32 bits à 0 (bit[31]=0 -> masque = 0)
    XGpio_DiscreteWrite(&mask_gpio, MASK_GPIO_CHANNEL, 0x00000000);
}

// Identifie les motifs fixes de la Version 2 (25x25) à ignorer lors de l'extraction
static bool estModuleFixeVersion2(int x, int y) {
    if (x <= 8 && y <= 8) return true;                         // Finder + Format Haut-Gauche
    if (x >= 17 && y <= 8) return true;                        // Finder + Format Haut-Droite
    if (x <= 8 && y >= 17) return true;                        // Finder + Format Bas-Gauche
    if (x == 6 || y == 6) return true;                         // Timing patterns
    if (x >= 16 && x <= 20 && y >= 16 && y <= 20) return true; // Alignment pattern (5x5)
    return false;
}

void GenererEtEnvoyerSequence(const char *texte, uint8_t sw_val_8bit) {
    uint8_t qrcode[qrcodegen_BUFFER_LEN_FOR_VERSION(QR_VERSION)];
    uint8_t tempBuffer[qrcodegen_BUFFER_LEN_FOR_VERSION(QR_VERSION)];

    // Encodage forcé en Version 2, niveau LOW (qrcodegen_Ecc_LOW)
    bool ok = qrcodegen_encodeText(texte, tempBuffer, qrcode,
                                   qrcodegen_Ecc_LOW,
                                   QR_VERSION, QR_VERSION,
                                   qrcodegen_Mask_0, false);

    if (!ok) {
        xil_printf("ERROR : Trop de caracteres pour un QR Version 2 LOW (max 32 bytes / 47 alphanum) !\r\n");
        ResetSequenceEtGpio();
        return;
    }

    // Parcours zigzag officiel pour extraire uniquement les 352 bits (Données + Reed-Solomon)
    int bit_idx = 0;
    for (int right = QR_SIZE - 1; right >= 1; right -= 2) {
        if (right == 6) right = 5;

        for (int vert = 0; vert < QR_SIZE; vert++) {
            for (int j = 0; j < 2; j++) {
                int x = right - j;
                bool upward = ((right + 1) & 2) == 0;
                int y = upward ? (QR_SIZE - 1 - vert) : vert;

                if (!estModuleFixeVersion2(x, y) && bit_idx < QR_TOTAL_BITS) {
                    bool bit = qrcodegen_getModule(qrcode, x, y);

                    // Annule le masque 0 ((x + y) % 2 == 0) pour avoir la donnée brute sans masque
                    if ((x + y) % 2 == 0) {
                        bit = !bit;
                    }

                    sequence_donnees[bit_idx] = bit ? NOIR : BLANC;
                    bit_idx++;
                }
            }
        }
    }

    // Écriture du masque (8 bits) et des 352 bits de la séquence sur l'AXI GPIO "mask" (32 bits)
    EcrireDansGpioMask(sw_val_8bit);
    xil_printf("Succes ! Masque 0x%02X et %d bits (NOIR/BLANC) ecrits dans le GPIO 'mask'.\r\n",
               sw_val_8bit, bit_idx);
}

void EcrireDansGpioMask(uint8_t masque_8bit) {
    // 1. Envoi des 22 paquets de 16 bits de la séquence (22 * 16 = 352 bits)
    //    Bit [31] = 1 (mode séquence) | Bit [30] = strobe | Bits [20:16] = index (0..21) | Bits [15:0] = données
    for (int paquet = 0; paquet < (QR_TOTAL_BITS / 16); paquet++) {
        u32 data_16bits = 0;

        for (int b = 0; b < 16; b++) {
            int index = paquet * 16 + b;
            if (sequence_donnees[index] == NOIR) {
                data_16bits |= (1U << b);
            }
        }

        u32 base_mot = (1U << 31) | ((u32)(paquet & 0x1F) << 16) | (data_16bits & 0xFFFF);

        // Front montant sur bit [30] pour valider l'écriture dans le registre VHDL
        XGpio_DiscreteWrite(&mask_gpio, MASK_GPIO_CHANNEL, base_mot);
        XGpio_DiscreteWrite(&mask_gpio, MASK_GPIO_CHANNEL, base_mot | (1U << 30));
        XGpio_DiscreteWrite(&mask_gpio, MASK_GPIO_CHANNEL, base_mot);
    }

    // 2. Envoi du numéro de masque (8 bits) : Bit [31] = 0 (mode masque), Bits [7:0] = masque_8bit
    XGpio_DiscreteWrite(&mask_gpio, MASK_GPIO_CHANNEL, (u32)(masque_8bit & 0xFF));
}

/************************** Routine d'Interruption *****************************/
void pushIsr(void *InstancePtr) {
    XGpio *GpioPtr = (XGpio *)InstancePtr;
    u32 btn_val = XGpio_DiscreteRead(GpioPtr, PUSH_CHANNEL);

    XGpio_InterruptDisable(GpioPtr, XGPIO_IR_CH1_MASK);

    if (btn_val & BTN_UP_MASK)     flag_generate_qr = true;
    if (btn_val & BTN_CENTER_MASK) flag_reset_qr = true;

    XGpio_InterruptClear(GpioPtr, XGPIO_IR_CH1_MASK);
    XGpio_InterruptEnable(GpioPtr, XGPIO_IR_CH1_MASK);
}

/************************** Configuration Interruptions ************************/
int SetupInterruptSystem(void) {
    int Result;
    XScuGic_Config *IntcConfig = XScuGic_LookupConfig(INTC_DEVICE_ID);
    if (NULL == IntcConfig) return XST_FAILURE;

    Result = XScuGic_CfgInitialize(&Intc, IntcConfig, IntcConfig->CpuBaseAddress);
    if (Result != XST_SUCCESS) return XST_FAILURE;

    XScuGic_SetPriorityTriggerType(&Intc, INTC_PUSH_INTERRUPT_ID, 0xA0, 0x3);
    Result = XScuGic_Connect(&Intc, INTC_PUSH_INTERRUPT_ID, (Xil_ExceptionHandler)pushIsr, &push);
    if (Result != XST_SUCCESS) return Result;

    XScuGic_Enable(&Intc, INTC_PUSH_INTERRUPT_ID);
    XGpio_InterruptEnable(&push, XGPIO_IR_CH1_MASK);
    XGpio_InterruptGlobalEnable(&push);

    Xil_ExceptionInit();
    Xil_ExceptionRegisterHandler(XIL_EXCEPTION_ID_INT, (Xil_ExceptionHandler)XScuGic_InterruptHandler, &Intc);
    Xil_ExceptionEnable();

    return XST_SUCCESS;
}
