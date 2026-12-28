use iced::border::Border;
use iced::widget::{container, qr_code};
use iced::{Background, Color, Element};

use crate::theme::RADIUS_MD;

/// Builds [`qr_code::Data`] for a pairing URI (`cineinsight-ios://...`).
/// Cache the returned `Data` in view state so the matrix is computed only when the URI changes.
pub fn qr_code_data(payload: &str) -> Result<qr_code::Data, qr_code::Error> {
    qr_code::Data::new(payload)
}

/// Crisp white-padded rounded QR code box (`#000000` modules on `#FFFFFF` pad) ensuring
/// reliable phone camera scanning in both STARVEIL Dark & Light modes.
pub fn qr_code_box<'a, Message: 'a>(data: &'a qr_code::Data, size: f32) -> Element<'a, Message> {
    qr_code_box_styled(data, size, 10.0, RADIUS_MD)
}

/// Configurable variant of [`qr_code_box`] for compact (`124px` Settings) vs popover (`156px`) QR codes.
pub fn qr_code_box_styled<'a, Message: 'a>(
    data: &'a qr_code::Data,
    size: f32,
    padding: f32,
    radius: f32,
) -> Element<'a, Message> {
    let widget = qr_code(data).total_size(size).style(|_| qr_code::Style {
        cell: Color::BLACK,
        background: Color::WHITE,
    });

    container(widget)
        .padding(padding)
        .style(move |_| container::Style {
            background: Some(Background::Color(Color::WHITE)),
            border: Border {
                color: Color::from_rgba(0.0, 0.0, 0.0, 0.08),
                width: 1.0,
                radius: radius.into(),
            },
            ..Default::default()
        })
        .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn qr_code_data_encodes_pairing_uri() {
        let uri = "cineinsight-ios://pair?host=192.168.1.50&port=18445&token=abcdef0123456789&fp=deadbeef&name=LivingRoom";
        assert!(qr_code_data(uri).is_ok());
    }
}
