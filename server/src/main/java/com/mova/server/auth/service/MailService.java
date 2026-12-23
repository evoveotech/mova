package com.mova.server.auth.service;

import jakarta.mail.internet.MimeMessage;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.mail.javamail.MimeMessageHelper;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;
import org.springframework.web.util.UriUtils;

import java.nio.charset.StandardCharsets;

/**
 * Outbound transactional mail (email verification, password reset).
 *
 * When {@code mova.mail.enabled=false} — the default — no SMTP is attempted
 * and the code/link is written to the app log so local dev and self-hosted
 * installs without a mail relay still work end to end. SMTP credentials come
 * from {@code MAIL_HOST}/{MAIL_PORT}/{MAIL_USERNAME}/{MAIL_PASSWORD}; send
 * failures are logged, never propagated — mail must not break the auth path.
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class MailService {

    private final ObjectProvider<JavaMailSender> mailSenderProvider;

    @Value("${mova.mail.enabled:false}")
    private boolean enabled;

    @Value("${mova.mail.from:MOVA <no-reply@mova.local>}")
    private String from;

    @Value("${mova.mail.public-base-url:http://localhost:8080}")
    private String publicBaseUrl;

    @Async
    public void sendVerificationEmail(String to, String code, String linkToken) {
        String link = confirmLink(linkToken);
        if (!enabled || mailSenderProvider.getIfAvailable() == null) {
            log.info("MAIL DISABLED — verification code for {}: {} (link: {})", to, code, link);
            return;
        }
        String subject = "Your MOVA verification code";
        String html = """
                <p>Your MOVA verification code is:</p>
                <p style="font-size:32px;font-weight:700;letter-spacing:8px;">%s</p>
                <p>It expires in a few minutes. You can also tap
                <a href="%s">this link</a> to verify.</p>
                <p>If you didn't create a MOVA account, ignore this email.</p>
                """.formatted(code, link);
        send(to, subject, html);
    }

    @Async
    public void sendPasswordResetEmail(String to, String resetToken) {
        String link = publicBaseUrl + "/reset-password.html?token="
                + UriUtils.encode(resetToken, StandardCharsets.UTF_8);
        if (!enabled || mailSenderProvider.getIfAvailable() == null) {
            log.info("MAIL DISABLED — password reset link for {}: {}", to, link);
            return;
        }
        String subject = "Reset your MOVA password";
        String html = """
                <p>We received a request to reset your MOVA password.</p>
                <p><a href="%s">Click here to choose a new password</a>
                — the link expires in 15 minutes.</p>
                <p>If you didn't request this, ignore this email; your password
                stays unchanged.</p>
                """.formatted(link);
        send(to, subject, html);
    }

    private String confirmLink(String linkToken) {
        return publicBaseUrl + "/api/v1/auth/email/confirm?token="
                + UriUtils.encode(linkToken, StandardCharsets.UTF_8);
    }

    private void send(String to, String subject, String html) {
        try {
            JavaMailSender sender = mailSenderProvider.getObject();
            MimeMessage message = sender.createMimeMessage();
            // Plain + HTML alternatives require a multipart container — a
            // NO-multipart helper throws "Not in multipart mode" at send time.
            MimeMessageHelper helper = new MimeMessageHelper(message, MimeMessageHelper.MULTIPART_MODE_MIXED, "UTF-8");
            helper.setFrom(from);
            helper.setTo(to);
            helper.setSubject(subject);
            helper.setText(stripTags(html), html);
            sender.send(message);
        } catch (Exception e) {
            log.error("Failed to send mail to {}: {}", to, e.getMessage());
        }
    }

    private static String stripTags(String html) {
        return html.replaceAll("<[^>]+>", " ").replaceAll("\\s+", " ").trim();
    }
}
