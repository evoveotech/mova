package com.mova.server.auth;

import com.mova.server.auth.service.MailService;
import jakarta.mail.internet.MimeMessage;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.test.util.ReflectionTestUtils;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/**
 * Regression test for the "Not in multipart mode" send failure: the
 * verification/reset mails carry a plain+HTML alternative body, which needs a
 * multipart container. Only fires when mail is actually enabled — invisible in
 * the log-code dev path. `MimeMessage.saveChanges()` performs the same content
 * assembly that real SMTP transport does, so it fails here the same way.
 */
class MailServiceTest {

    private MailService mailService(JavaMailSender sender) {
        ObjectProvider<JavaMailSender> provider = mock(ObjectProvider.class);
        when(provider.getIfAvailable()).thenReturn(sender);
        when(provider.getObject()).thenReturn(sender);
        MailService svc = new MailService(provider);
        ReflectionTestUtils.setField(svc, "enabled", true);
        ReflectionTestUtils.setField(svc, "from", "MOVA <support-mova@evoveo.com>");
        ReflectionTestUtils.setField(svc, "publicBaseUrl", "http://localhost:8080");
        return svc;
    }

    /** Decoded HTML body part: multipart/mixed → multipart/alternative →
     *  text/html. javamail un-QPs the content for us. */
    private static String htmlBody(MimeMessage m) throws Exception {
        var mixed = (jakarta.mail.Multipart) m.getContent();
        var alt = (jakarta.mail.Multipart) mixed.getBodyPart(0).getContent();
        return (String) alt.getBodyPart(1).getContent();
    }

    @Test
    void verificationEmail_assemblesAndSends() throws Exception {
        JavaMailSender sender = mock(JavaMailSender.class);
        when(sender.createMimeMessage()).thenAnswer(i -> new MimeMessage((jakarta.mail.Session) null));

        mailService(sender).sendVerificationEmail("user@test.dev", "123456", "tok123");

        ArgumentCaptor<MimeMessage> captor = ArgumentCaptor.forClass(MimeMessage.class);
        verify(sender).send(captor.capture());
        MimeMessage sent = captor.getValue();
        sent.saveChanges();   // throws "Not in multipart mode" if the helper misconfigured
        assertTrue(sent.getContentType().startsWith("multipart/"), sent.getContentType());
        assertEquals("Your MOVA verification code", sent.getSubject());
        String html = htmlBody(sent);
        assertTrue(html.contains("123456"));
        assertTrue(html.contains("/api/v1/auth/email/confirm?token=tok123"));
    }

    @Test
    void resetEmail_assemblesAndSends() throws Exception {
        JavaMailSender sender = mock(JavaMailSender.class);
        when(sender.createMimeMessage()).thenAnswer(i -> new MimeMessage((jakarta.mail.Session) null));

        mailService(sender).sendPasswordResetEmail("user@test.dev", "reset123");

        ArgumentCaptor<MimeMessage> captor = ArgumentCaptor.forClass(MimeMessage.class);
        verify(sender).send(captor.capture());
        MimeMessage sent = captor.getValue();
        sent.saveChanges();
        assertTrue(sent.getContentType().startsWith("multipart/"), sent.getContentType());
        assertTrue(htmlBody(sent).contains("reset-password.html?token=reset123"));
    }

    @Test
    void disabledMail_logsInsteadOfSending() {
        JavaMailSender sender = mock(JavaMailSender.class);
        ObjectProvider<JavaMailSender> provider = mock(ObjectProvider.class);
        when(provider.getIfAvailable()).thenReturn(sender);
        MailService svc = new MailService(provider);
        // enabled stays false → no SMTP, no interaction with the sender
        svc.sendVerificationEmail("user@test.dev", "123456", "tok");
        verify(sender, never()).send(any(MimeMessage.class));
    }
}
